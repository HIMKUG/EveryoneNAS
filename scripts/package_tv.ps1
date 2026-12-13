#Requires -Version 7
# Assemble a new, self-contained preview from already built, checked binaries.
param(
  [Parameter(Mandatory)][string]$FlutterRelease,
  [Parameter(Mandatory)][string]$RustRelease,
  [Parameter(Mandatory)][string]$PeerLinkRelease,
  [Parameter(Mandatory)][string]$ToolsRoot,
  [Parameter(Mandatory)][string]$Destination
)
$ErrorActionPreference='Stop'
$root=(Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
function Assert-NasFileHash([string]$FilePath,[string]$Expected) {
    if ((Get-FileHash -LiteralPath $FilePath -Algorithm SHA256).Hash -ne $Expected) {
        throw "Hash mismatch for $FilePath"
    }
}
Assert-NasFileHash "$ToolsRoot\video\ffmpeg.exe" '90A67FC4BF07BBF4A996D890BD94BA09F38550ABACB3B425C3BB0B7BA9933421'
Assert-NasFileHash "$ToolsRoot\video\ffprobe.exe" '4AF976137FAE454A33C67F32B297621ED921F4AE418754E14BF6C53B5E99105C'
Assert-NasFileHash "$ToolsRoot\rclone\rclone.exe" 'A85E45EA173C71FBA29698C784A2AF6173A3BAAFC522E67B409C3DE6C4AD80C7'
if ((Test-Path -LiteralPath $Destination) -or (Test-Path -LiteralPath "$Destination.zip")) {
    throw "Select an unused preview path: $Destination"
}
$dest=(New-Item -ItemType Directory -Path $Destination).FullName
$tools=New-Item -ItemType Directory -Path "$dest\tools"
$docs=New-Item -ItemType Directory -Path "$dest\docs"
$examples=New-Item -ItemType Directory -Path "$dest\examples\plugins"
Copy-Item -LiteralPath "$FlutterRelease\lanvault_app.exe","$FlutterRelease\flutter_windows.dll","$RustRelease\lanvault_ffi.dll","$root\LICENSE" -Destination $dest
Copy-Item -LiteralPath "$FlutterRelease\data" -Recurse -Destination $dest
Copy-Item -LiteralPath "$root\examples\plugins\tag-by-type" -Recurse -Destination $examples.FullName
Copy-Item -LiteralPath "$root\docs\TV.md" -Destination "$dest\使用说明.md"
foreach ($doc in 'PLUGIN_API','CLOUD','DRIVES','NETWORK_STATUS','PEERLINK','TV') {
    Copy-Item -LiteralPath "$root\docs\$doc.md" -Destination $docs.FullName
}
Copy-Item -LiteralPath "$ToolsRoot\video\ffmpeg.exe","$ToolsRoot\video\ffprobe.exe","$ToolsRoot\rclone\rclone.exe","$ToolsRoot\rclone\rclone-LICENSE.txt","$PeerLinkRelease\everyonenas-peerlink.exe","$RustRelease\lanvault-relay.exe","$root\third_party\notices\ffmpeg-GPLv3.txt" -Destination $tools.FullName
Copy-Item -LiteralPath "$root\flutter_app\assets\tv\LICENSE" -Destination "$tools\hls-js-LICENSE.txt"
foreach($asset in 'index.html','tv.js','tv.css','hls.min.js'){
    Assert-NasFileHash "$dest\data\flutter_assets\assets\tv\$asset" (Get-FileHash -LiteralPath "$root\flutter_app\assets\tv\$asset").Hash
}
if (Get-ChildItem -LiteralPath $dest -File -Recurse | Where-Object {$_.Extension -in '.db','.conf','.key','.pem','.jks','.pfx','.sqlite','.part'}) {throw 'Unexpected runtime data in release tree'}
[IO.Compression.ZipFile]::CreateFromDirectory($dest,"$dest.zip",[IO.Compression.CompressionLevel]::Fastest,$true)
Get-FileHash -LiteralPath "$dest.zip"
