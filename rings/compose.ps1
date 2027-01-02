# Local Windows sender. No browser, wallet connection or external service.
param([switch]$Exercise)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$win=New-Object Windows.Forms.Form
$win.Text='Lean Rings'
$win.StartPosition='CenterScreen'
$win.FormBorderStyle='FixedDialog'
$win.MaximizeBox=$false
$win.Font=New-Object Drawing.Font('Segoe UI',11)
$win.ClientSize=New-Object Drawing.Size(552,352)
$win.BackColor=[Drawing.Color]::White
function Add-Control($kind,$x,$y,$w,$h,$value) {
  $c=New-Object "Windows.Forms.$kind"
  $c.Location=New-Object Drawing.Point($x,$y)
  $c.Size=New-Object Drawing.Size($w,$h)
  $c.Text=$value
  $win.Controls.Add($c)
  return $c
}
$title=Add-Control Label 24 20 392 42 'Send a sealed memo'
$title.Font=New-Object Drawing.Font('Segoe UI Semibold',18)
$port=Add-Control ComboBox 424 27 100 28 ''
$port.DropDownStyle='DropDownList'
function Refresh-Ports {
  $previous=[string]$port.SelectedItem
  $port.Items.Clear()
  foreach($p in [IO.Ports.SerialPort]::GetPortNames()){[void]$port.Items.Add($p)}
  if($port.Items.Contains($previous)){$port.SelectedItem=$previous}
  elseif($port.Items.Count -eq 1){$port.SelectedIndex=0}
}
Refresh-Ports
$port.Add_DropDown({ Refresh-Ports })
$description=Add-Control Label 26 70 500 47 'USB demo for Lean Rings. Replaces the current memo on the badge. Use test messages only.'
$description.ForeColor=[Drawing.Color]::FromArgb(68,79,103)
$entry=Add-Control TextBox 28 126 496 38 ''
$entry.Font=New-Object Drawing.Font('Segoe UI',14)
$entry.MaxLength=48
$count=Add-Control Label 26 170 240 28 '0 / 48'
$send=Add-Control Button 28 217 496 46 'Encrypt and send to badge'
$send.BackColor=[Drawing.Color]::FromArgb(36,87,201)
$send.ForeColor=[Drawing.Color]::White
$send.FlatStyle='Flat'
$send.FlatAppearance.BorderSize=0
$status=Add-Control Label 26 280 500 64 'Open Lean Rings or leave the badge on its home screen.'
$win.AcceptButton=$send
$entry.Add_TextChanged({$count.Text=([string]$entry.Text.Length)+' / 48'})
function Send-Note {
  if(!$port.SelectedItem) { $status.Text='Choose the USB port for your badge.'; return }
  if(!$entry.Text.Trim() -or $entry.Text -notmatch '^[ -~]{1,48}$'){
    $status.Text='Enter 1 to 48 characters using English letters, numbers or punctuation.'; return
  }
  $send.Enabled=$false
  $entry.Enabled=$false
  $status.Text='Pairing with the badge and encrypting locally...'
  $win.Refresh()
  try {
    $hash=[Security.Cryptography.SHA256]::Create()
    try {$hex=[BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::ASCII.GetBytes($entry.Text))).Replace('-','').ToLowerInvariant()}
    finally {$hash.Dispose()}
    $reply=$entry.Text | & powershell.exe -NoProfile -File (Join-Path $PSScriptRoot 'usb.ps1') -Port $port.SelectedItem -Inbox -FromPipe 2>$null
    if($LASTEXITCODE -ne 0 -or !($reply -match 'Memo delivered')){throw 'delivery'}
    $entry.Clear()
    $status.Text='Press SELECT on the badge. Compare the SHA-256 prefix '+$hex.Substring(0,12)+'.'
    $script:success=$true
  } catch {
    $status.Text='Could not deliver. Check the USB port, close any serial monitor and make sure Lean Rings 0.3 is installed.'
    if($Exercise){throw}
  } finally { $entry.Enabled=$true; $send.Enabled=$true }
}
$send.Add_Click({ Send-Note })
try {
  if($Exercise){
    if(!$port.Items.Contains('COM4')){throw 'Test port missing'}
    $port.SelectedItem='COM4'
    $entry.Text='Sixteen letters.Third line here.0123456789ABCDEF'
    Send-Note
    if(!$script:success){throw 'No delivery'}
    $status.Text
  } else { [void]$win.ShowDialog() }
} finally {$win.Dispose()}
