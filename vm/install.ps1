# Install the offline Lean VM app on a BP26. Never overwrites the separate Lean wallet.
[CmdletBinding(DefaultParameterSetName='Install')]
param(
  [Parameter(Mandatory=$true,ParameterSetName='Install')][ValidatePattern('^COM[0-9]+$')][string]$Port,
  [Parameter(Mandatory=$true)][string]$Folder,
  [Parameter(Mandatory=$true,ParameterSetName='Check')][switch]$CheckOnly
)
$ErrorActionPreference='Stop'
$App='lean-vm'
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
$wasm=[IO.File]::ReadAllBytes((Join-Path $dir 'app.wasm'))
$json=[IO.File]::ReadAllBytes((Join-Path $dir 'app.json'))
$manifest=[Text.Encoding]::UTF8.GetString($json)|ConvertFrom-Json
if($manifest.id -cne $App -or $manifest.permissions.Count -or $manifest.version -ne '0.1.0'){throw 'Unexpected app'}
if((Get-Sha $wasm) -cne 'f21af68d7dc18f8806ba9201dc2f34b5c3c806675f979eee8d582375304449c5'){throw 'Expected the tested Lean VM 0.1.0 binary'}
if($CheckOnly){'Lean VM 0.1.0 checked offline';return}
$s=Open-Badge $Port
try {
  [void](Send-Line $s 'open home')
  Send-File $s 'app.wasm' $wasm
  Send-File $s 'app.json' $json
  $boot=Send-Line $s 'lua run lean-vm'
  if($boot -notmatch 'vm: ready 37'){$boot+=Wait-Text $s 'vm: ready 37|trap|too long' 10}
  if($boot -notmatch 'vm: ready 37'){throw 'Could not confirm startup. Check Apps > Lean VM.'}
  'Lean VM is ready. SELECT runs Vault.'
} finally {$s.Close()}
