$f = Join-Path $PSScriptRoot 'android\app\src\main\AndroidManifest.xml'
if (-not (Test-Path $f)) {
  Write-Host 'AndroidManifest.xml not found. Run "flutter create" first.'
  exit 1
}
$c = Get-Content $f -Raw
if ($c -match 'READ_SMS') {
  Write-Host 'SMS permissions already present.'
  exit 0
}
$perm = '<uses-permission android:name="android.permission.READ_SMS"/>' + "`r`n    " +
        '<uses-permission android:name="android.permission.RECEIVE_SMS"/>' + "`r`n    "
$c = $c -replace '<application', ($perm + '<application')
Set-Content -Path $f -Value $c -NoNewline
Write-Host 'SMS permissions added to AndroidManifest.xml'
