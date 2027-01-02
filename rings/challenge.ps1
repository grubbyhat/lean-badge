# Optional. Needs the GitHub CLI with workflow run access to the demo repo.
param([ValidatePattern('^COM[0-9]+$')][string]$Port, [long]$RunId=0)
$ErrorActionPreference='Stop'
$repo='grubbyhat/lean-badge'
$usb=Join-Path $PSScriptRoot 'usb.ps1'
if(!$Port){
  $ports=@([IO.Ports.SerialPort]::GetPortNames())
  if(!$ports.Count){throw 'Connect the badge by USB.'}
  if($ports.Count -eq 1){$Port=$ports[0]}
  else {$Port=Read-Host ('Badge port ('+($ports -join ', ')+')')}
}
if ($Port -notmatch '^COM[0-9]+$'){throw 'Choose the badge serial port.'}
if(!$RunId) {
  Write-Host 'Helius Privacy Rings  /  Blind challenge' -ForegroundColor Cyan
  Write-Host 'A public GitHub workflow will encrypt a random code for this demo inbox.'
  Write-Host 'Its public address, encrypted memo and hash are public. No funds are involved.'
  Write-Host 'Delivery replaces the current demo memo.'
  if((Read-Host "Use $Port and create a challenge? [y/N]") -ne 'y'){return}
  $dest=& powershell.exe -NoProfile -File $usb -Port $Port -Inbox
  if($LASTEXITCODE -ne 0 -or $dest -notmatch '^04[0-9a-f]{64}$'){throw 'No inbox found.'}
  $url=gh workflow run rings.yml -R $repo --ref lean-rings -f "receiver=$dest"
  if($LASTEXITCODE -ne 0 -or "$url" -notmatch '/actions/runs/([0-9]+)'){throw 'Could not start workflow. Check your GitHub CLI access.'}
  $RunId=[long]$Matches[1]
}
if($RunId -le 0){throw 'Invalid run number'}
Write-Host "https://github.com/$repo/actions/runs/$RunId"
Write-Host 'Waiting for the Helius SDK to seal a memo...'
$ready=$false
for($i=0;$i -lt 48;$i++){
  $names=gh api "repos/$repo/actions/runs/$RunId/artifacts" --jq '.artifacts[].name'
  if($LASTEXITCODE){throw 'Cannot read the workflow artifacts.'}
  if($names -contains 'sealed-memo'){$ready=$true; break}
  Start-Sleep 5
}
if(!$ready){throw 'Challenge unavailable. Check the run link.'}
$dir=Join-Path ([IO.Path]::GetTempPath()) ('lean-challenge-'+[Guid]::NewGuid().ToString('N'))
gh run download $RunId -R $repo -n sealed-memo -D $dir
if($LASTEXITCODE){throw 'Download failed.'}
$hash=(Get-Content -Raw -LiteralPath (Join-Path $dir 'commitment.txt')).Trim()
if($hash -notmatch '^[0-9a-f]{64}$'){throw 'Invalid SHA-256.'}
Write-Host 'SHA-256 committed before opening' -ForegroundColor Cyan
for($i=0;$i -lt 64;$i+=16){Write-Host $hash.Substring($i,16)}
& powershell.exe -NoProfile -File $usb -Port $Port -Inbox -Letter (Join-Path $dir 'letter.bin')
if($LASTEXITCODE){throw 'Delivery failed.'}
Write-Host 'Press SELECT again to compare the four lines.'
