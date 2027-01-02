# Collect the PUBLIC proof only. Press SELECT on the finished Lean VM result.
[CmdletBinding()]
param(
  [Parameter(Mandatory=$true)][ValidatePattern('^COM[0-9]+$')][string]$Port,
  [Parameter(Mandatory=$true)][string]$Path
)
$ErrorActionPreference='Stop'
if(Test-Path -LiteralPath $Path){ throw 'Choose a new proof file name' }
$s=New-Object IO.Ports.SerialPort $Port,115200,'None',8,'One'
$s.DtrEnable=$false
$s.RtsEnable=$false
$s.ReadBufferSize=1048576
$s.ReadTimeout=2000
$s.Encoding=[Text.Encoding]::ASCII
$frames=@{}
$s.Open()
try {
  'Press SELECT on the Lean VM result screen now.'
  $watch=[Diagnostics.Stopwatch]::StartNew()
  while($watch.Elapsed.TotalSeconds -lt 80){
    try {$line=$s.ReadLine()} catch [TimeoutException] {continue}
    if($line -match 'vmp (\d{3}) ([a-f0-9]+)\s*$'){
      $id=[int]$Matches[1]
      $part=$Matches[2]
      if($id -gt 385 -or $id -lt 0){throw 'Bad index'}
      if($part.Length -ne $(if($id -lt 385){192}else{34})){throw "Check frame $id"}
      if($frames.ContainsKey($id)){throw 'Duplicate frame'}
      $frames[$id]=$part
    }
    if($line -match 'vm: exported 36977'){break}
  }
} finally {$s.Close()}
if($frames.Count -ne 386){throw "Got $($frames.Count) of 386 frames. Repeat the export from the same result."}
$hex=-join (0..385|ForEach-Object {$frames[$_]})
$bytes=New-Object byte[] 36977
for($i=0;$i -lt $bytes.Length;$i++){$bytes[$i]=[Convert]::ToByte($hex.Substring(2*$i,2),16)}
$stream=[IO.File]::Open($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path),[IO.FileMode]::CreateNew)
try {$stream.Write($bytes,0,$bytes.Length)} finally {$stream.Dispose()}
"Saved $($bytes.Length) bytes. Run node vm/verify.mjs on the file to check it."
