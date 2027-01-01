// Local responses only. No RPC provider, bridge or wallet integration.
const digits='123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz'
function encode(b){
  let n=0n,s=''
  for(const x of b)n=n*256n+BigInt(x)
  while(n){s=digits[Number(n%58n)]+s;n/=58n}
  for(const x of b){if(x)break;s='1'+s}
  return s
}
const dave='B8ELyMUJmw2GBrEKdpmUiMwydzHAQhoCanE6iSYB8KzZ'
const account='3d53c24b38360ed3813a23dfb2dfd820ab5821cb7929a38d2eaab252e8382595'
  +'d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a'+'00'.repeat(32)
const record={data:[btoa(String.fromCharCode(...account.match(/../g).map(v=>parseInt(v,16)))),'base64']}
const random=()=>crypto.getRandomValues(new Uint8Array(32))
const token=()=>Array.from(random(),x=>x.toString(16).padStart(2,'0')).join('')
export function simulation(firmware){
  let balance=5000000000n,blockhash='',receipt='',height=1,payer=''
  const identity={id:'eLEAN1',secret:token(),key:token().slice(0,32),claimed:true,owner:'Demo',poll:600,mesh:1}
  const value=v=>Response.json({result:{context:{slot:height},value:v}})
  const reject=()=>Response.json({error:'Unavailable in the demo'},{status:400})
  return async (url,options={})=>{
    if(String(url)==='solana-os.wasm')return new Response(firmware,{headers:{'Content-Type':'application/wasm'}})
    const path=new URL(url,'https://demo.invalid').pathname
    if(path==='/api/badge/hello')return Response.json({...identity,time:Math.floor(Date.now()/1000)})
    if(path!=='/api/device/apps/lean/rpc')return reject()
    try{
      const {method,params}=JSON.parse(options.body)
      switch(method){
        case 'getBalance':payer=params[0];return value(String(balance))
        case 'getMultipleAccounts':return value([params[0][0]===dave?record:false,false,false,false])
        case 'getLatestBlockhash':
          blockhash=encode(random())
          return value({blockhash,lastValidBlockHeight:height+150})
        case 'getSignatureStatuses':
          return value([receipt&&params[0][0]===receipt?{confirmationStatus:'confirmed',err:null}:false])
        case 'sendTransaction':{
          const packet=Uint8Array.from(atob(params[0]),c=>c.charCodeAt(0))
          if(packet.length!==284||packet[0]!==1||encode(packet.slice(69,101))!==payer)return reject()
          const hash=encode(packet.slice(197,229))
          const key=await crypto.subtle.importKey('raw',packet.slice(69,101),'Ed25519',false,['verify'])
          if(!await crypto.subtle.verify('Ed25519',key,packet.slice(1,65),packet.slice(65)))return reject()
          const cost=new DataView(packet.buffer).getBigUint64(239,true)+5000n
          if(hash!==blockhash||cost>balance)return reject()
          blockhash='';balance-=cost;height++
          receipt=encode(packet.slice(1,65))
          return Response.json({result:receipt})
        }
        default:return reject()
      }
    }catch{return reject()}
  }
}
