import {createRuntime, collectRun} from "@prologue/sdk"
import {createNativeModelHost} from "@prologue/sdk/native"
import {ledger} from "./ledger.js"

const post = (id, kind, payload={}) => window.webkit.messageHandlers.dropagent.postMessage({id,kind,v:1,...payload})
const clock = () => ({wallTimeMs:Date.now(),monotonicMs:Math.floor(performance.now())})
const deny = () => { throw new Error("HOST_CAPABILITY_MISSING") }
const string = {type:"string",minLength:1}
const nullable = {type:["string","null"]}
const array = items => ({type:"array",items})
const object = properties => ({type:"object",required:Object.keys(properties),properties})
const schemas = {
  todos:object({todos:array(object({task:string,owner:nullable,due:nullable}))}),
  points:object({points:{...array(string),minItems:1}}),
  quotes:object({quotes:array({}),data:array({})}),
  json:{type:"object"}
}

// A trusted, per-operation adapter. Do not load URL content in this script world.
// There is no general fetch, file access, shell or credential mutation RPC.
function nativeHost(state, request) {
  const {id,endpoint,credentialRef} = request
  const snapshot = {ref:credentialRef,label:"model",state:"ready",version:1}
  const capabilities = {clock:"present", network:"present",storage:"present",secrets:"present", sandbox:"absent",
    "workspace.read":"absent","workspace.write":"absent","workspace.command":"absent","resource.intake":"absent"}
  return createNativeModelHost({
    storage:ledger(state.rows,async rows=>{
      await post(id,"checkpoint",{data:JSON.stringify({rows,session:state.session,run:state.run})})
      state.rows = rows
    }),
    async handshake() {
      const version=await post(id,"hello",{protocol:5})
      if(version!==1) deny()
      return {ownerSubjectId:"local",runtimeInstanceId:id,hostInstanceId:id,clockBaseline:clock(),
        manifest:{schemaVersion:1,protocol:{major:5,minor:0},hostInstanceId:id,platform:"macos",
          capabilities,commandEscalation:false,detached:false}}
    },
    async readClock() {return clock()},
    async allowNetwork(channels) { if(Object.keys(channels).some(k=>k!=="model" && channels[k])) deny() },
    async claimModelImage(ticket) {
      const receipt=await post(id,"claim",{ticket})
      return {...receipt, destroy:async()=>{await post(id,"release",{stageId:receipt.stageId})}}
    },
    async listCredentials(){ return [snapshot] },
    async inspectCredential({ref}) { if(ref.id!==credentialRef.id) deny(); return snapshot },
    async prepareModelNetwork(input) {
      if (state.pending || state.sent || input.channel!=="model" || input.endpoint!==endpoint ||
          input.credentialRef?.id!==credentialRef.id || input.credentialRef.revision!==credentialRef.revision || (input.method??"POST")!=="POST" ||
          input.body.byteLength>2_000_000) deny()
      state.pending = input
      return {id}
    },
    async executeModelNetwork(input) {
      if (input.handle.id!==id || !state.pending || state.sent) deny()
      const check = await input.beforeDispatch?.()
      if(state.abort.signal.aborted) return "cancelled"
      check?.()
      const packet=state.pending
      state.pending=undefined
      state.frame=input.onFrame
      state.sequence=0
      state.sent=true
      input.onDispatched?.()
      const count=await post(id,"send",{endpoint,attachments:packet.attachments??[],scheme:packet.authScheme,headers:packet.extraHeaders??{},
        body:new TextDecoder("utf-8",{fatal:true}).decode(packet.body)})
      state.frame=undefined
      if(state.abort.signal.aborted) return "cancelled"
      if(count!==state.sequence) throw Error("missing frame")
      state.finished=true
      return "completed"
    },
    async cancelModelNetwork() {await post(id,"stop")},
    async inspectModelNetwork(){return {status:state.finished?"completed":"failed",dispatched:!!state.sent,retryable:false}},
  })
}

let live
window.dropAgent = {
  frame(id,sequence,text){
    if(live?.id!==id || !live.frame || sequence!==live.sequence) throw Error("stale")
    live.frame(text)
    return ++live.sequence
  },
  cancel(id){ if(live?.id===id) live.abort.abort() },
  async perform(request) {
    if(live) deny()
    const {id,endpoint,model,protocol,credentialRef,messages,extraction}=request
    const saved=JSON.parse(request.previous||"{}")
    const state=live={id,abort:new AbortController(),rows:saved.rows,session:saved.session}
    let rt
    try {
      const host=nativeHost(state,request)
      rt=await createRuntime({host,app:{appId:"local.dropagent",appVersion:"0.3.0"},network:{model:true},
        preset:"model-only",require:["secrets","storage","network"]})
      const entry=rt.models.register({name:id,protocol,endpoint,model,purposes:[],
        capabilities:{structuredOutput:false,promptCache:false,tools:false}})
      const signal=state.abort.signal
      if(request.probe){
        const status=await rt.probeModel({ref:entry.ref,credentialRef,signal,timeoutMs:30000})
        if(!status.reachable) throw Error("probe failed")
        return JSON.stringify({text:"",probe:true})
      }
      const session=state.session?await rt.sessions.open(state.session):await rt.sessions.create()
      if(!session) throw Error("missing session")
      state.session=session.ref
      const target=rt.models.resolve({ref:entry.ref})
      const attachments=[]
      for(const ticket of request.tickets??[]){
        const image=await rt.resources.claimModelImage(ticket)
        attachments.push({ref:image.ref,as:"original"})
      }
      const schema=schemas[extraction]
      const run=await session.startRun({protocol:target.protocol,model:target.model,endpoint:target.endpoint,
        messages,credentialRef,...(attachments.length?{attachments}:{}),timeoutMs:180000,idleTimeoutMs:45000,
        ...(schema?{params:{structured:{mode:"local",schema}}}:{})})
      state.run=run.ref
      let events=Promise.resolve(), deltas=""
      const flush=()=>{
        const text=deltas
        deltas=""
        if(text) events=events.then(()=>post(id,"progress",{text}))
      }
      const result=await collectRun(run,{signal,maxEvents:20000,maxTextChars:500000,onEvent:event=>{
        if(event.type==="text-delta"){
          deltas+=event.text
          if(deltas.length>=48 || deltas.includes("\n")) flush()
        }
      }})
      if(result.truncated) { await run.cancel(); throw Error("truncated") }
      flush()
      await events
      const stop=result.terminal.stopReason
      if(result.state!=="completed" || ["max-tokens","refusal","content-filter","tool-use"].includes(stop) ||
          !result.text.trim() || result.toolCalls.length) {
        return JSON.stringify({text:"",error:stop || result.terminal.error?.code || result.state})
      }
      await session.replay(run.ref)
      const usage=result.usage.at(-1)
      const tokens=part=>part?.source==="reported"?part.tokens:undefined
      return JSON.stringify({text:result.text,session:session.ref.id,run:run.ref.id,
        input:tokens(usage?.input),output:tokens(usage?.output),total:tokens(usage?.total)})
    } catch(error) {
      return JSON.stringify({text:"",error:error?.code||"MODEL_REQUEST_FAILED"})
    } finally {
      try {await rt?.shutdown()} finally {live=undefined}
    }
  }
}
