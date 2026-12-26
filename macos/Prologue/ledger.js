// One SDK session per encrypted snapshot. Only publish mutations after the native
// write has completed. WebKit processes never hold the storage encryption key.
const key = row => JSON.stringify([row.kind, row.id])
const refuse = () => { throw new Error("STORAGE_CONFLICT") }
const encode = bytes => {
  let text = ""
  for (let n=0;n<bytes.length;n+=8192) text += String.fromCharCode(...bytes.subarray(n,n+8192))
  return btoa(text)
}
export function ledger(previous, checkpoint) {
  let rows = new Map(previous ?? [])
  let pending = Promise.resolve()
  const transaction = operation => {
    const next = pending.then(async () => {
      const batch = new Map(rows)
      const result = operation(batch)
      await checkpoint(Array.from(batch))
      rows = batch
      return result
    })
    pending = next.catch(() => {})
    return next
  }
  const commitBatch = inputs => transaction(batch => inputs.map(input => {
    const {kind,id,expectedVersion,metadata,secureBody,batchAction} = input
    const prior = batch.get(key(input))?.record
    if ((prior?.version ?? 0) !== expectedVersion) refuse()
    if (batchAction) {
      if (!prior || prior.tombstoned) refuse()
      if (batchAction === "discard") batch.delete(key(input))
      else if (batchAction !== "compare") refuse()
      return structuredClone(prior)
    }
    const record = {kind,id,version:expectedVersion+1,metadata:structuredClone(metadata),
      hasSecureBody:secureBody !== undefined,updatedAtMs:Date.now(),tombstoned:false}
    batch.set(key(input),{record,body:secureBody === undefined ? null : encode(secureBody)})
    return structuredClone(record)
  }))
  return {
    async get(address) { await pending; return structuredClone(rows.get(key(address))?.record) },
    async list({kind,limit=100,cursor}) {
      await pending
      const all = [...rows.values()].map(value=>value.record).filter(row=>row.kind===kind)
      all.sort((a,b)=>a.id===b.id?0:a.id<b.id?-1:1)
      const start = cursor ? Number(cursor) : 0
      if (!Number.isSafeInteger(start) || start<0 || limit<1) refuse()
      return {records:structuredClone(all.slice(start,start+limit)), cursor:start+limit<all.length?String(start+limit):undefined}
    },
    commitBatch,
    async commit(input) { return (await commitBatch([input]))[0] },
    remove(input) { return transaction(batch=>{
      const old = batch.get(key(input))?.record
      if (!old || old.version!==input.expectedVersion) refuse()
      const record = {...old,version:old.version+1,updatedAtMs:Date.now(),metadata:{},hasSecureBody:false,tombstoned:true}
      batch.set(key(input),{record,body:null})
      return structuredClone(record)
    }) },
    purge(address) { return transaction(batch=>{
      const prior = batch.get(key(address))
      if (prior && !prior.record.tombstoned) refuse()
      batch.delete(key(address))
    }) },
    discard(address) { return transaction(batch=>{ batch.delete(key(address)) }) },
    async readSecure(address) {
      await pending
      const body = rows.get(key(address))?.body
      if (typeof body!=="string") refuse()
      return Uint8Array.from(atob(body), c=>c.charCodeAt(0))
    }
  }
}
