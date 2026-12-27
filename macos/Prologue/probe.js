import {createRuntime, collectRun} from "@prologue/sdk"
import {createMemoryHost} from "@prologue/sdk/testing"
async function verify() {
  const host = createMemoryHost()
  const runtime = await createRuntime({host, app:{appId:"molis-drop.probe",appVersion:"1.0.0"}, network:{model:true}, preset:"model-only"})
  const cred = await host.writeCredential({label:"fixture",secret:{plaintext:new TextEncoder().encode("synthetic")}})
  const session = await runtime.sessions.create()
  const run = await session.startRun({protocol:"openai-compatible", endpoint:"https://example.com/v1/chat/completions", model:"fixture",credentialRef:cred.ref,messages:[{role:"user",text:"test"}]})
  const done = await collectRun(run,{signal:new AbortController().signal,maxTextChars:256,maxEvents:100})
  if(done.text !== "Hello" || done.state !== "completed") throw Error(JSON.stringify(done))
  await runtime.shutdown()
  const emit = n => window.webkit.messageHandlers.probe.postMessage(n)
  await emit(0)
  for(let i=1;i<=300;i++){ await new Promise(resolve=>setTimeout(resolve,1000)); await emit(i) }
}
verify().catch(error=>window.webkit.messageHandlers.probe.postMessage(String(error)+" "+error.stack))
