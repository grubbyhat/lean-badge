# BP26 offline Lean Rings demo. Specify the badge serial port explicitly.
[CmdletBinding(DefaultParameterSetName='Receive')]
param(
  [Parameter(Mandatory=$true)][ValidatePattern('^COM[0-9]+$')][string]$Port,
  [Parameter(Mandatory=$true,ParameterSetName='Install')][string]$Folder,
  [Parameter(Mandatory=$true,ParameterSetName='Memo')][switch]$Inbox,
  [Parameter(ParameterSetName='Memo')][string]$Letter,
  [Parameter(ParameterSetName='Memo')][switch]$FromPipe,
  [Parameter(ParameterSetName='Memo')][switch]$Sdk,
  [Parameter(ParameterSetName='Receive')][switch]$Exercise
)
$ErrorActionPreference='Stop'
$App='lean-rings'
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

function Start-Inbox($serial) {
  [void](Send-Line $serial 'open home')
  $boot=Send-Line $serial 'lua run lean-rings'
  if($boot -notmatch 'rings: menu 9'){$boot+=Wait-Text $serial 'rings: menu 9|trap|too long' 16}
  if($boot -notmatch 'rings: menu 9' -or $boot -notmatch 'rings-view (04[0-9a-f]{64})'){throw 'No inbox found. Check Lean Rings and close other serial apps.'}
  return $Matches[1]
}
if($Inbox) {
  $s=Open-Badge $Port
  try {
    $dest=Start-Inbox $s
    if(!$Letter -and !$FromPipe){ return $dest }
    if($Letter){
      $packet=[IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $Letter).Path)
    } else {
      $text=[Console]::ReadLine()
      if($text -notmatch '^[ -~]{1,48}
$dir=(Resolve-Path $Folder).Path
$manifest=Get-Content -Raw -LiteralPath (Join-Path $dir 'app.json') | ConvertFrom-Json
if ($manifest.id -ne $App -or $manifest.version -ne "0.3.0" -or $manifest.permissions.Count -ne 0) { throw 'Expected offline lean-rings' }

  $packet=[IO.File]::ReadAllBytes((Join-Path $dir 'extra.bin'))
  if ($packet.Length -ne 142) { throw 'Expected 142 byte SDK example' }
  $s=Open-Badge $Port
  try {
    [void](Send-Line $s 'open home')
    foreach($file in 'app.wasm','app.json') {
      $b=[IO.File]::ReadAllBytes((Join-Path $dir $file))
      Send-File $s $file $b
      "sent $file, $($b.Length) bytes"
    }
    Send-File $s 'inbox.bin' $packet
    'sent inbox.bin'
    (Send-Line $s 'lua list') -split "\n" | Where-Object { $_ -match 'lean-rings|error' }
  } finally { $s.Close() }
  return
}
$s=Open-Badge $Port
$p=New-Object System.Diagnostics.Process
$p.StartInfo.FileName=(Get-Command node.exe).Source
$p.StartInfo.Arguments='"'+(Join-Path $PSScriptRoot 'receive.mjs')+'"'
$p.StartInfo.UseShellExecute=$false
$p.StartInfo.CreateNoWindow=$true
$p.StartInfo.RedirectStandardInput=$true
$p.StartInfo.RedirectStandardOutput=$true
$sent=$false
try {
  [void]$p.Start()
  $pub=$p.StandardOutput.ReadLine()
  if($pub -notmatch '^04[0-9a-f]{64}$'){throw 'Bad public viewing key'}
  $b=[byte[]]@(for ($j=0;$j -lt 66;$j+=2){[Convert]::ToByte($pub.Substring($j,2),16)})
  [void](Send-Line $s 'open home')
  Send-File $s 'viewer.bin' $b
  $sent=$true
  $x=Send-Line $s 'lua run lean-rings'
  if($x -notmatch 'rings: menu 9'){$x+=Wait-Text $s 'rings: menu 9|trap|too long' 18}
  if($x -notmatch 'rings: menu 9'){throw 'Rings failed to start'}
  Start-Sleep -Milliseconds 500
  $x=Send-Line $s 'key left'
  if ($x -notmatch 'rings: menu 3'){$x+=Wait-Text $s 'rings: menu 3' 3}
  if ($x -notmatch 'rings: menu 3'){throw 'External mode unavailable. Load the SDK example inbox file.'}
  'Match receiver '+$pub.Substring(2,8).ToUpper()+' and select a demo amount.'
  $x=''
  if ($Exercise) {
    foreach($k in 'up','up','select'){
       Start-Sleep -Milliseconds 400
       $x+=Send-Line $s "key $k"
    }
  }
  $x+=Wait-Text $s 'rings: sealed|rings: invalid|too long|trap|abort' 60
  if($x -notmatch '(?s)rings-head ([0-9a-f]{142}).*?rings-tail ([0-9a-f]{142})'){throw 'No output. Pairing closed.'}
  $p.StandardInput.WriteLine($Matches[1]+$Matches[2])
  $p.StandardInput.Close()
  $result=$p.StandardOutput.ReadLine()
  if(!$p.WaitForExit(5000) -or $p.ExitCode -ne 0 -or !$result){throw 'Could not decode output.'}
  $result
  if ($Exercise -and $result -notmatch '750000000 lamports'){throw 'Wrong amount'}
  $x -split "\n"|Where-Object { $_ -match 'rings: sealed' }
  (Send-Line $s 'lua mem') -split "\n"|Where-Object {$_ -match 'most wasm|last error'}
} finally {
  try {
    if(!$p.HasExited){$p.StandardInput.Close(); [void]$p.WaitForExit(2000)}
    if($sent){
      [void](Send-Line $s 'open home')
      Send-File $s 'viewer.bin' ([byte[]]@(0))
      [void](Send-Line $s 'lua run lean-rings')
    }
  } finally {$p.Dispose(); $s.Close()}
} -or !$text.Trim()){throw 'Use up to 48 printable ASCII characters.'}
      $action=if($Sdk){'send-sdk'}else{'send'}
      $sealed=$text | & node.exe (Join-Path $PSScriptRoot 'memo.mjs') $action $dest
      if($LASTEXITCODE -ne 0){throw 'Encryption failed.'}
      $packet=[Convert]::FromBase64String($sealed)
    }
    if($packet.Length -lt 178 -or $packet.Length -gt 225 -or ([BitConverter]::ToString($packet,59,33)).Replace('-','') -ne $dest) {throw 'Wrong memo or recipient.'}
    [void](Send-Line $s 'open home')
    Send-File $s 'letter.bin' $packet
    if((Start-Inbox $s) -ne $dest){ throw 'Inbox changed. Check the badge.' }
    return 'Memo delivered. Press SELECT on the badge.'
  } finally { $s.Close() }
}
if($Folder) {
$dir=(Resolve-Path $Folder).Path
$manifest=Get-Content -Raw -LiteralPath (Join-Path $dir 'app.json') | ConvertFrom-Json
if ($manifest.id -ne $App -or $manifest.version -ne "0.3.0" -or $manifest.permissions.Count -ne 0) { throw 'Expected offline lean-rings' }

  $packet=[IO.File]::ReadAllBytes((Join-Path $dir 'extra.bin'))
  if ($packet.Length -ne 142) { throw 'Expected 142 byte SDK example' }
  $s=Open-Badge $Port
  try {
    [void](Send-Line $s 'open home')
    foreach($file in 'app.wasm','app.json') {
      $b=[IO.File]::ReadAllBytes((Join-Path $dir $file))
      Send-File $s $file $b
      "sent $file, $($b.Length) bytes"
    }
    Send-File $s 'inbox.bin' $packet
    'sent inbox.bin'
    (Send-Line $s 'lua list') -split "\n" | Where-Object { $_ -match 'lean-rings|error' }
  } finally { $s.Close() }
  return
}
$s=Open-Badge $Port
$p=New-Object System.Diagnostics.Process
$p.StartInfo.FileName=(Get-Command node.exe).Source
$p.StartInfo.Arguments='"'+(Join-Path $PSScriptRoot 'receive.mjs')+'"'
$p.StartInfo.UseShellExecute=$false
$p.StartInfo.CreateNoWindow=$true
$p.StartInfo.RedirectStandardInput=$true
$p.StartInfo.RedirectStandardOutput=$true
$sent=$false
try {
  [void]$p.Start()
  $pub=$p.StandardOutput.ReadLine()
  if($pub -notmatch '^04[0-9a-f]{64}$'){throw 'Bad public viewing key'}
  $b=[byte[]]@(for ($j=0;$j -lt 66;$j+=2){[Convert]::ToByte($pub.Substring($j,2),16)})
  [void](Send-Line $s 'open home')
  Send-File $s 'viewer.bin' $b
  $sent=$true
  $x=Send-Line $s 'lua run lean-rings'
  if($x -notmatch 'rings: menu 9'){$x+=Wait-Text $s 'rings: menu 9|trap|too long' 18}
  if($x -notmatch 'rings: menu 9'){throw 'Rings failed to start'}
  Start-Sleep -Milliseconds 500
  $x=Send-Line $s 'key left'
  if ($x -notmatch 'rings: menu 3'){$x+=Wait-Text $s 'rings: menu 3' 3}
  if ($x -notmatch 'rings: menu 3'){throw 'External mode unavailable. Load the SDK example inbox file.'}
  'Match receiver '+$pub.Substring(2,8).ToUpper()+' and select a demo amount.'
  $x=''
  if ($Exercise) {
    foreach($k in 'up','up','select'){
       Start-Sleep -Milliseconds 400
       $x+=Send-Line $s "key $k"
    }
  }
  $x+=Wait-Text $s 'rings: sealed|rings: invalid|too long|trap|abort' 60
  if($x -notmatch '(?s)rings-head ([0-9a-f]{142}).*?rings-tail ([0-9a-f]{142})'){throw 'No output. Pairing closed.'}
  $p.StandardInput.WriteLine($Matches[1]+$Matches[2])
  $p.StandardInput.Close()
  $result=$p.StandardOutput.ReadLine()
  if(!$p.WaitForExit(5000) -or $p.ExitCode -ne 0 -or !$result){throw 'Could not decode output.'}
  $result
  if ($Exercise -and $result -notmatch '750000000 lamports'){throw 'Wrong amount'}
  $x -split "\n"|Where-Object { $_ -match 'rings: sealed' }
  (Send-Line $s 'lua mem') -split "\n"|Where-Object {$_ -match 'most wasm|last error'}
} finally {
  try {
    if(!$p.HasExited){$p.StandardInput.Close(); [void]$p.WaitForExit(2000)}
    if($sent){
      [void](Send-Line $s 'open home')
      Send-File $s 'viewer.bin' ([byte[]]@(0))
      [void](Send-Line $s 'lua run lean-rings')
    }
  } finally {$p.Dispose(); $s.Close()}
}
