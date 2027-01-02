# Read only. No spending keys, registration, proving, deposits or payment submission.
param([string]$Signature,[string]$Port,[string]$SdkFolder)
$ErrorActionPreference='Stop'
if(!$Port) {
  $ports=@([IO.Ports.SerialPort]::GetPortNames())
  if(!$ports.Count){throw 'Connect the badge by USB.'}
  if($ports.Count -eq 1){$Port=$ports[0]} else {$Port=Read-Host ('Badge port ('+($ports -join ', ')+')')}
}
if($Port -notmatch '^COM[0-9]+$'){throw 'Choose the badge serial port.'}
if(!$Signature){$Signature=(Read-Host 'Paste a finalized Helius private SOL devnet transaction signature').Trim()}
if($Signature -cnotmatch '^[1-9A-HJ-NP-Za-km-z]{86,88}$'){throw 'Expected a Solana transaction signature.'}
if(!$SdkFolder){$SdkFolder=Join-Path $env:TEMP 'lean-bp26-dev-73e274d'}
$dir=(Resolve-Path -LiteralPath $SdkFolder).Path
if(!(Test-Path -LiteralPath (Join-Path $dir 'node_modules/@heliuslabs/spr/package.json'))){throw 'Helius SDK runtime missing.'}
$usb=Join-Path $PSScriptRoot '../rings/usb.ps1'
$dest=& powershell.exe -NoProfile -File $usb -Port $Port -Inbox
if($LASTEXITCODE -ne 0 -or $dest -notmatch '^04[0-9a-f]{64}$'){throw 'Lean Rings did not return its public address.'}
# Resolve packages from the installed SDK directory. Only the read-only entry point
# is copied into the throwaway work directory.
$work=Join-Path $dir ('read-'+[guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $work)
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'read.mjs') -Destination $work
$node=(Get-Command node.exe).Source
$start=New-Object Diagnostics.ProcessStartInfo
$start.FileName=$node
$start.UseShellExecute=$false
$start.CreateNoWindow=$true
$start.RedirectStandardOutput=$true
$start.RedirectStandardError=$true
$start.WorkingDirectory=$work
$start.EnvironmentVariables.Clear()
$start.EnvironmentVariables['SYSTEMROOT']=$env:SYSTEMROOT
$start.EnvironmentVariables['SOLANA_RPC_URL']=$env:SOLANA_RPC_URL
if(!$env:SOLANA_RPC_URL){$start.EnvironmentVariables['SOLANA_RPC_URL']=[Environment]::GetEnvironmentVariable('SOLANA_RPC_URL','User')}
$start.Arguments='--permission --allow-fs-read=. --allow-fs-read="../node_modules" --allow-fs-read="../package.json" --allow-fs-write=./receipt.json --allow-fs-write=./output.bin read.mjs '+$Signature+' '+$dest
$p=[Diagnostics.Process]::Start($start)
try{
  $err=$p.StandardError.ReadToEndAsync()
  $reply=$p.StandardOutput.ReadToEnd()
  $p.WaitForExit()
  if($p.ExitCode -ne 0){throw ('Receipt unavailable. '+$reply)}
  $reply
} finally {$p.Dispose()}
& powershell.exe -NoProfile -File $usb -Port $Port -PaymentFolder $work
if($LASTEXITCODE){throw 'Delivery failed.'}
