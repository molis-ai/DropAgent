import assert from "node:assert/strict"
import {readFileSync} from "node:fs"
import {runInThisContext} from "node:vm"
let previous="", sent=0, answer="山雀 7319", mode="normal"
const packets=[]
globalThis.window={webkit:{messageHandlers:{molisDrop:{async postMessage(m){
  if(m.kind==="hello") return mode==="mismatch"?0:1
  if(m.kind==="checkpoint"){previous=m.data;return}
  if(m.kind!=="send") return
  packets.push(JSON.parse(m.body))
  sent++
  packets.at(-1).transport = {headers:m.headers,scheme:m.scheme,endpoint:m.endpoint}
  const frame = payload => "data: "+JSON.stringify(payload)+"\n\n"
  const frames = mode==="responses" ? [
    frame({type:"response.output_text.delta",output_index:0,content_index:0,item_id:"msg",delta:answer}),
    frame({type:"response.completed",response:{status:"completed",model:"test",output:[
      {type:"message",id:"msg",role:"assistant",content:[{type:"output_text",text:answer}]}]}})
  ] : mode==="anthropic" ? [
    frame({type:"message_start",message:{type:"message",model:"test",role:"assistant",content:[]}}),
    frame({type:"content_block_start",index:0,content_block:{type:"text",text:""}}),
    frame({type:"content_block_delta",index:0,delta:{type:"text_delta",text:answer}}),
    frame({type:"content_block_stop",index:0}),
    frame({type:"message_delta",delta:{stop_reason:"end_turn"}}),
    frame({type:"message_stop"})
  ] : [
    'data: '+JSON.stringify({choices:[{delta:{content:answer},finish_reason:mode==="truncated"?"length":"stop"}]})+'\n\n',
    "data: [DONE]\n\n"
  ]
  if(mode==="failure") throw Error("request failed")
  for(let i=0;i<frames.length;i++) window.molisDrop.frame(m.id,i,frames[i])
  return frames.length+(mode==="missing"?1:0)
}}}}}
runInThisContext(readFileSync(".build/prologue/prologue.js","utf8"))
const config={id:"fixture",model:"test",endpoint:"https://example.org/v1/chat/completions",protocol:"openai-compatible",
  credentialRef:{id:"credential",kind:"credential",revision:1},messages:[{role:"user",text:"first"}]}
async function perform(options={}) {
  return JSON.parse(await window.molisDrop.perform({...config,...options}))
}
const initial=await perform()
console.log("first",initial,sent)
assert.equal(initial.text,answer)
assert.equal(sent,1)
assert.equal(packets[0].messages.at(-1).content,"first")
const again=await perform({previous,messages:[...config.messages,{role:"assistant",text:answer},{role:"user",text:"second"}]})
assert.equal(again.session,initial.session)
assert.notEqual(again.run,initial.run)
assert.equal(packets[1].messages.length,3)
answer='{"todos":[]}'
assert.equal((await perform({extraction:"todos"})).text,answer)
answer='{"todos":[{"task":"bad"}]}'
assert.ok((await perform({extraction:"todos"})).error)
mode="failure"
assert.ok((await perform()).error)
assert.equal(sent,5)
mode="mismatch"
assert.ok((await perform()).error)
assert.equal(sent,5)
answer="山雀 7319"
for(const failure of ["truncated","missing"]) {
  mode=failure
  assert.ok((await perform()).error)
}
mode="responses"
const responses="https://example.org/v1/responses"
assert.equal((await perform({endpoint:responses,protocol:"openai-responses"})).text, answer)
assert.deepEqual(packets.at(-1).transport,{headers:{},scheme:"bearer",endpoint:responses})
assert.ok(JSON.stringify(packets.at(-1).input).includes("first"))
mode="anthropic"
const messages="https://example.org/v1/messages"
assert.equal((await perform({endpoint:messages,protocol:"anthropic-compatible"})).text, answer)
assert.deepEqual(packets.at(-1).transport,{headers:{"anthropic-version":"2023-06-01"},scheme:"x-api-key",endpoint:messages})
assert.ok(JSON.stringify(packets.at(-1).messages).includes("first"))
assert.equal(sent,9)
console.log("SDK bridge passed all three protocols, restart, extraction, missing frame, rejection and no retry")
