# Install a separate offline verifier on Solana OS via USB.
param(
  [Parameter(Mandatory=$true)][ValidatePattern('^COM[0-9]+$')][string]$Port,
  [string]$Folder=$PSScriptRoot,
  [string]$PublicProof=(Join-Path $PSScriptRoot 'proof.bin')
)
$ErrorActionPreference='Stop'
$App='lean-zk'
function Get-Sha([byte[]]$b) { $h=[Security.Cryptography.SHA256]::Create(); -join ($h.ComputeHash($b) | ForEach-Object { $_.ToString('x2') }) }

function Open-Badge([string]$name) {
  $s = New-Object IO.Ports.SerialPort $name,115200,'None',8,'One'
  $s.DtrEnable=$false; $s.RtsEnable=$false; $s.ReadBufferSize=1048576; $s.WriteTimeout=10000
  $s.Encoding=[Text.Encoding]::GetEncoding(28591); $s.Open(); $s
}
function Wait-Text($s,[string]$re,[int]$sec) {
  $b=New-Object Text.StringBuilder; $t=[Diagnostics.Stopwatch]::StartNew()
  while ($t.Elapsed.TotalSeconds -lt $sec) {
    $x=$s.ReadExisting()
    if ($x) { [void]$b.Append($x); if ($b.ToString() -match $re) { break } } else { Start-Sleep -Milliseconds 10 }
  }
  $b.ToString()
}
function Send-Line($s,[string]$c,[string]$until='sol>\s*$',[int]$sec=8) { [void]$s.ReadExisting(); $s.Write("$c`r`n"); Wait-Text $s $until $sec }
function Send-File($s,[string]$name,[byte[]]$bytes) {
  $b64=[Convert]::ToBase64String($bytes); $at=0
  $s.Write("lua recv $App $name $($bytes.Length) $(Get-Sha $bytes)`r`n")
  while ($true) {
    $r = Wait-Text $s 'recv: (ready|more) \d+\r?\n|recv: ok \d+|recv: error [^\r\n]+[\r\n]|usage: lua' 15
    if ($r -match "recv: ok $($bytes.Length)\b") { return }
    if ($r -match 'recv: error ([^\r\n]+)') { throw "Badge refused ${name} after $at of $($b64.Length) characters: $($Matches[1])" }
    if ($r -match 'usage: lua') { throw 'This Solana OS is too old to take files over USB (needs 2.3.0).' }
    if ($r -notmatch 'recv: (?:ready|more) (\d+)') { throw "No answer from the badge while sending $name." }
    $n=[Math]::Min([int]$Matches[1],$b64.Length-$at); for ($k=0; $k -lt $n; $k+=96) { $s.Write($b64.Substring($at+$k,[Math]::Min(96,$n-$k))); Start-Sleep -Milliseconds 15 }; $at+=$n
  }
}


$dir=(Resolve-Path -LiteralPath $Folder).Path
$manifest=Get-Content -Raw -LiteralPath (Join-Path $dir 'app.json') | ConvertFrom-Json
if($manifest.id -ne $App -or $manifest.permissions.Count -ne 0 -or $manifest.version -ne '0.1.0'){throw 'Wrong verifier build'}
$proof=[IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $PublicProof).Path)
if($proof.Length -ne 288){throw 'Expected 288 public bytes from the Helius SDK'}
$s=Open-Badge $Port
try{
  [void](Send-Line $s 'open home')
  foreach($name in 'app.wasm','app.json'){
    Send-File $s $name ([IO.File]::ReadAllBytes((Join-Path $dir $name)))
  }
  Send-File $s 'proof.bin' $proof
  $x=Send-Line $s 'lua run lean-zk'
  if($x -notmatch 'zk: ready'){$x+=Wait-Text $s 'zk: ready|trap|too long' 8}
  if($x -notmatch 'zk: ready 0'){throw 'Check the badge screen for a start error'}
  'Lean ZK ready. Select to verify, left or right to change the test.'
} finally {$s.Close()}
