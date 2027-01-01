import {simulation} from './network.mjs'
const digest='54b7ec903968bf296da2ecbebbb9bd9eb5de1b2589481cdeb5a2ea6492331596'
const osHash='33f0bf42cda8d9592e9f9e95430ddc5c25ba2b19532df1f8fa03411685d50877'
const manifestHash='1dad2ba3cc37044593fc28b1b42fb942c1e223e722542e889d411337a68b7ae9'
const blockHashes=['d0abffb1043f4e745efcb528218a3fe55588b152385b9d7134ecf3b55ce878ef','dcb48d40cf1b0bdd8d2859f73548f20ad6d16e82a1bdcb97d60a71052434dd7c','fa6191bc91f5971f23e6a3ea8bd589632426b03dbc0187cabf611cc51caf711d','bfd40d7ded124fe13b2e5b5b90c112ab6ccac0e0e262aed44f86a42e7c2e33ce']
const captureHash='93d707393f4e8d97418b8ddcb396703eb5c4623aa3cc2ca50f88a6c806e2420b'
const $=s=>document.querySelector(s)
const board=$('#board'),loading=$('#loading'),ctx=$('canvas').getContext('2d',{alpha:false})
const mint=$('#mint'),copyStatus=$('#copyStatus')
let feedback
$('#copyCA').onclick=async()=>{
  clearTimeout(feedback)
  $('.contract').classList.add('show')
  try{
    await navigator.clipboard.writeText(mint.textContent)
    copyStatus.textContent='Copied'
  }catch{
    const range=document.createRange()
    range.selectNodeContents(mint)
    const selection=window.getSelection()
    selection.removeAllRanges()
    selection.addRange(range)
    copyStatus.textContent='Address selected. Copy manually.'
  }
  feedback=setTimeout(()=>{
    copyStatus.textContent=''
    $('.contract').classList.remove('show')
  },copyStatus.textContent==='Copied'?2200:9000)
}
let os,ready=false
$('#hash').textContent='SHA-256  '+digest
function place(el,x,y){
  el.style.left=x/68.58*100+'%'
  el.style.top=y/104.97*100+'%'
  board.append(el)
  return el
}
const lights=[[19.58,5.84],[25.57,5.82],[31.56,5.84],[37.4,5.84],[43.28,5.84],[49.15,5.82],[64.96,26.75],[64.92,56.77]].map(([x,y])=>{
  const l=place(document.createElement('div'),x,y)
  l.className='led';l.ariaHidden='true'
  return l
})
const keys=[[16.18,75.56,'Up'],[16.18,91.82,'Down'],[8.6,83.69,'Left'],[23.84,83.69,'Right'],[50.35,88.77,'Select'],[59.96,78.61,'Cancel']].map(([x,y,name],i)=>{
  const b=place(document.createElement('button'),x,y)
  b.className='switch'
  b.ariaLabel=name
  const label=b.appendChild(document.createElement('span'))
  label.textContent=name.toUpperCase()
  b.onpointerdown=e=>{if(e.button===0){b.setPointerCapture(e.pointerId);hold(i)}}
  b.onlostpointercapture=()=>release(i)
  b.onclick=e=>{b.blur();if(!e.detail)tap(i)}
  return b
})
const pressed=new Map()
function update(){
  if(!ready)return
  let mask=0
  for(const i of pressed.keys())mask|=os._emu_button_line(i)
  os._emu_buttons_set(mask)
}
function hold(i){
  if(!ready)return
  pending=[]
  const old=pressed.get(i)
  if(old){clearTimeout(old.timer);pressed.delete(i);update()}
  pressed.set(i,{time:performance.now()})
  keys[i]?.classList.add('active')
  update()
}
function release(i){
  const key=pressed.get(i)
  if(!key)return
  clearTimeout(key.timer)
  key.timer=setTimeout(()=>{pressed.delete(i);keys[i]?.classList.remove('active');update()},Math.max(0,85+key.time-performance.now()))
}
function tap(i){hold(i);release(i)}
const codes=['ArrowUp','ArrowDown','ArrowLeft','ArrowRight','Enter','Escape','KeyH']
addEventListener('keydown',e=>{
  if(e.altKey||e.metaKey||e.ctrlKey||$('dialog[open]'))return
  const k=e.code==='Home'?6:codes.indexOf(e.code)
  if(k<0||k===4&&e.target.matches('a,button'))return
  e.preventDefault()
  if(!e.repeat)hold(k)
})
addEventListener('keyup',e=>release(e.code==='Home'?6:codes.indexOf(e.code)))
addEventListener('blur',()=>{for(const k of pressed.keys())release(k)})
for(const link of document.querySelectorAll('[data-open]')){
  const d=$('#'+link.dataset.open)
  link.onclick=()=>{
    link.blur()
    if(d.id==='proofs')history.replaceState(null,'','#proofs')
    d.showModal()
    d.scrollTop=0
  }
  d.onclose=()=>{
    if(location.hash==='#'+d.id || (d.id==='proofs' && location.hash==='#proof'))
      history.replaceState(null,'',location.pathname+location.search)
  }
  d.querySelector('.close').onclick=()=>d.close()
  d.onclick=e=>{if(e.target===d){const b=d.getBoundingClientRect();if(e.clientX<b.left||e.clientX>b.right||e.clientY<b.top||e.clientY>b.bottom)d.close()}}
}

function routeDialog(){
  const wanted=({'#install':'install','#proof':'proofs','#proofs':'proofs'})[location.hash]
  const open=$('dialog[open]')
  if(open && open.id!==wanted)open.close()
  if(wanted){
    const d=document.getElementById(wanted)
    if(!d.open)d.showModal()
    d.scrollTop=0
  }
}
addEventListener('hashchange',routeDialog)
routeDialog()
for(const btn of document.querySelectorAll('[data-copy]')){
  const el=document.getElementById(btn.dataset.copy)
  btn.onclick=async()=>{
    try{
      await navigator.clipboard.writeText(el.textContent)
      btn.textContent='Copied'
    }catch{
      const sel=getSelection()
      sel.selectAllChildren(el)
      btn.textContent='Selected — copy manually'
    }
    setTimeout(()=>btn.textContent='Copy commands',3000)
  }
}
const run=()=>os.ccall('emu_console',null,['string'],['lua run lean'])
const shortcut=$('#openLean')
const inLean=()=>os.ccall('emu_current_app','string',[],[])==='lua'
shortcut.onclick=()=>{
  shortcut.blur()
  if(!ready)return
  if(inLean())tap(6)
  else run()
}
$('#bootKey').onclick=()=>{$('#guide').close();tap(6)}
const tip=$('#tip'),intro=tip.innerHTML
tip.hidden=true
let pending=[]
let frame=-1,leds=-1,recipient=false,lastTip=''
function guide(message=''){
  if(message===lastTip)return
  lastTip=message
  if(message)tip.textContent=message
  else tip.innerHTML=intro
}
// Pinned Solana OS 2.5.1 has no initial-text API. Match only the exact
// recipient title, blank field and fresh keyboard before typing. Fall back
// to manual entry for other layouts. Never press OK or confirm a payment.
function guideLean(data){
  const stamp=(y,h)=>data.subarray(y*1280,(y+h)*1280).reduce((n,v)=>Math.imul(n^v,16777619),2166136261)>>>0
  const entering=stamp(24,16)===2078900205
  if(entering&&!recipient&&stamp(40,30)===3385665109&&stamp(73,135)===3080684199){
    pending=['down right right select','left left select','down right right right select','up up left select','up up left left']
  }
  if(!entering)pending=[]
  if(pending.length){
    os.ccall('emu_console',null,['string'],['key '+pending.shift()])
  }
  recipient=entering
  guide(entering?'Select the check mark to continue. Cancel deletes a letter.':'Select replays a recorded block. Install on your badge for live blocks.')
}
function draw(){
  if(!os)return
  if(frame!==os._emu_frame()){
    frame=os._emu_frame()
    const data=new Uint8ClampedArray(os.HEAPU8.buffer,os._emu_framebuffer(),320*240*4)
    ctx.putImageData(new ImageData(data,320,240),0,0)
    // Do not expose a deposit QR or live explorer link for the throwaway demo.
    const active=inLean()
    const label=active?'Home':'Open Lean'
    if(ready&&shortcut.textContent!==label)shortcut.textContent=label
    if(active){
      guideLean(data)
      let white=0,edges=0,prev=false
      for(let y=60;y<172;y+=4)for(let x=96;x<224;x++){
        const at=(y*320+x)*4
        const bright=data[at]>210&&data[at+1]>210&&data[at+2]>210
        if(bright)white++
        if(bright!==prev)edges++
        prev=bright
      }
      if(white>650&&edges>180){
        // Green completion LEDs distinguish Sent from Receive. Keep the
        // original amount and payee from the firmware on a completed receipt.
        const rgb=os.HEAPU32.subarray(os._emu_leds()>>>2,(os._emu_leds()>>>2)+8)
        const sent=rgb.every(c=>(c>>8&255)>(c&255)&&!(c>>16))
        ctx.fillStyle='#050609'
        if(sent)ctx.fillRect(0,52,320,131)
        else ctx.fillRect(0,22,320,201)
        ctx.fillStyle='white';ctx.font='18px Arial';ctx.textAlign='center'
        ctx.fillText(sent?'Signature verified':'Demo wallet',160,111)
        ctx.fillText(sent?'Simulated transfer':'Deposits disabled',160,139)
      }
      ctx.fillStyle='#172040';ctx.fillRect(93,0,111,19)
      ctx.fillStyle='#9de9ce';ctx.font='bold 13px Arial';ctx.textAlign='center';ctx.fillText('Demo SOL',148,14)
    }else{
      pending=[]
      recipient=false
      guide()
    }
  }
  if(leds!==os._emu_leds_version()){
    leds=os._emu_leds_version()
    lights.forEach((l,i)=>{
      const c=os.HEAPU32[(os._emu_leds()>>>2)+i]
      if(!c)l.style.removeProperty('--lit')
      else l.style.setProperty('--lit','rgb('+[16,8,0].map(n=>Math.min(255,(c>>n&255)*18)).join(',')+')')
    })
  }
  requestAnimationFrame(draw)
}
async function asset(path,hash){
  const r=await fetch(path,{credentials:'omit'})
  if(!r.ok)throw Error('Missing '+path)
  const data=new Uint8Array(await r.arrayBuffer())
  const sum=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',data)),x=>x.toString(16).padStart(2,'0')).join('')
  if(path==='app.wasm')$('#binaryStatus').textContent=sum===hash
    ? 'The app file matches the SHA-256 recorded for build d2eb964.'
    : 'The app file failed the SHA-256 check.'
  if(sum!==hash)throw Error('Unexpected build of '+path)
  return data
}
async function start(){
  const [firmware,manifest,binary,recording,...block]=await Promise.all([asset('os/solana-os.wasm',osHash),asset('app.json',manifestHash),asset('app.wasm',digest),asset('mainnet.bin',captureHash),...blockHashes.map((hash,i)=>asset('slot'+i+'.bin',hash))])
  // No firmware requests leave this page. Keep emulator storage in memory.
  window.fetch=simulation(firmware)
  const str=s=>({t:1,h:Array.from(new TextEncoder().encode(s+'\0'),x=>x.toString(16).padStart(2,'0')).join('')})
  let consoleReady=false
  const log=s=>{if(String(s).includes('console ready'))consoleReady=true}
  os=await window.SolanaOS({
    locateFile:p=>p,print:log,printErr:log,server:'https://demo.invalid',
    emuPrefix:'lean-demo:',nvs:{wifi:{ssid:str('Emulator Guest'),pass:str('')}},nvsSave(){},
    onRestart:()=>location.reload()
  })
  draw()
  for(let i=0;!consoleReady&&i<150;i++)await new Promise(r=>setTimeout(r,50))
  const dir='/sdcard/hh/apps/lean'
  os.FS.mkdirTree(dir)
  os.FS.writeFile(dir+'/app.json',manifest)
  // Mount the exact release bytes. The app yields after each step on all hosts.
  os.FS.writeFile(dir+'/app.wasm',binary)
  os.FS.mkdirTree(dir+'/files')
  os.FS.writeFile(dir+'/files/relay.txt',new TextEncoder().encode('replay'))
  os.FS.writeFile(dir+'/files/mainnet.bin',recording)
  block.forEach((bytes,i)=>os.FS.writeFile(dir+'/files/slot'+i+'.bin',bytes))
  // Launch once after mounting the app. BOOT and Cancel stay under OS control.
  run()
  for(let i=0;i<80&&!inLean();i++)await new Promise(r=>setTimeout(r,25))
  shortcut.textContent=inLean()?'Home':'Open Lean'
  shortcut.disabled=false
  ready=true
  tip.hidden=false
  loading.hidden=true
}
start().catch(e=>{if($('#binaryStatus').textContent.startsWith('Checking'))$('#binaryStatus').textContent='Could not check the app file.';loading.hidden=false;loading.textContent='Could not start Solana OS. Reload to retry.';console.error(e)})

