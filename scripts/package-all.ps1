# Builds every PureSheen plugin (the suite and the single-module plugins of installer\products.csv) and packages each:
#   dist\<Name>-Setup-<version>.exe      the installer
#   dist\<Name>-<version>-Manual.zip     the .vst3 folder, the .clap file, "How to install.txt" and the licence files, for
#                                        people who would rather copy plain files than run an exe
# and, when it packages all of them:
#   dist\PureSheen-Complete-Setup-<version>.exe   one installer with a checklist of all the plugins
# <Name> is the plugin's name with hyphens: PureSheen-EQ-Setup-0.8.0.exe. All come from the static-runtime Release build
# in build-release, never from scripts\build.bat: the people these go to need no Visual C++ redistributable. The script
# fails if a packaged binary imports it.
#
#   powershell -ExecutionPolicy Bypass -File scripts\package-all.ps1
#     -Only eq,tape    only these plugins (their ids in products.csv; "suite" is the suite)
#     -SkipBuild       package what is already built
#     -CompleteOnly    only the all-in-one installer, not the separate packages (it still needs every plugin built)
#     -TestRoot <dir>  installers that install below <dir> without admin rights (files named ...-TEST.exe; no zip)
param(
    [string[]] $Only,
    [switch] $SkipBuild,
    [switch] $CompleteOnly,
    [string] $TestRoot
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$buildDir = Join-Path $root "build-release"
$distDir = Join-Path $root "dist"
$payloadRoot = Join-Path $root "installer\payload"
# Goes in every zip's text. The AGPL gives whoever gets a build the right to its source.
$sourceNote = "https://github.com/Kujar3/PureSheen-Dynamics"

function Fail ([string] $message) {
    Write-Host "FAILED: $message" -ForegroundColor Red
    exit 1
}

# Native tools report through their exit code.
function Run ([string] $what, [scriptblock] $command) {
    & $command
    if ($LASTEXITCODE -ne 0) { Fail "$what (exit code $LASTEXITCODE)" }
}

#------------------------------------------------------------------------------
# Tools
$iscc = @(
    (Join-Path $env:LOCALAPPDATA "Programs\Inno Setup 6\ISCC.exe"),
    (Join-Path ${env:ProgramFiles(x86)} "Inno Setup 6\ISCC.exe"),
    (Join-Path $env:ProgramFiles "Inno Setup 6\ISCC.exe")
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $iscc) { Fail "Inno Setup 6 not found. Install it from https://jrsoftware.org/isdl.php" }

if (-not $env:VSCMD_VER) {
    $vcvars = @(
        "C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat",
        "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat"
    ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $vcvars) { Fail "Visual Studio (vcvars64.bat) not found" }

    # Take over the environment vcvars sets up: cl, link and dumpbin.
    foreach ($line in (cmd /c "`"$vcvars`" >nul && set")) {
        $split = $line.IndexOf("=")
        if ($split -gt 0) { Set-Item -LiteralPath ("env:" + $line.Substring(0, $split)) -Value $line.Substring($split + 1) }
    }
}

#------------------------------------------------------------------------------
# What to package
$version = (Select-String -LiteralPath (Join-Path $root "CMakeLists.txt") -Pattern '^project\(PureSheen VERSION ([0-9.]+)').Matches[0].Groups[1].Value
if (-not $version) { Fail "no version in CMakeLists.txt" }

$products = Import-Csv -LiteralPath (Join-Path $root "installer\products.csv")
if ($Only -and $CompleteOnly) { Fail "-Only and -CompleteOnly exclude each other: the all-in-one installer has every plugin" }
if ($Only) {
    $Only = $Only | ForEach-Object { $_ -split "," }
    foreach ($id in $Only) {
        if (-not ($products | Where-Object { $_.id -eq $id })) { Fail "'$id' is not in installer\products.csv" }
    }
    $products = $products | Where-Object { $Only -contains $_.id }
}

function Target-Of ($product) { if ($product.id -eq "suite") { "PureSheen" } else { "PureSheen_" + $product.id } }

# The helper Claude starts to reach the suite (suite only).
$bridgeExe = Join-Path $buildDir "PureSheenBridge_artefacts\Release\PureSheenBridge.exe"

#------------------------------------------------------------------------------
# Build
if (-not $SkipBuild) {
    Run "configure" { cmake -S $root -B $buildDir -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded }
    $targets = @()
    foreach ($p in $products) {
        $t = Target-Of $p
        $targets += "${t}_VST3", "${t}_CLAP"
        if ($p.id -eq "suite") { $targets += "${t}_Standalone", "PureSheenBridge" }
    }
    Run "build" { cmake --build $buildDir --target $targets }
}

#------------------------------------------------------------------------------
# The binaries, checked
$failedRuntime = @()
foreach ($p in $products) {
    $art = Join-Path $buildDir ((Target-Of $p) + "_artefacts\Release")
    # FL Studio would leave the plugin out of its sections (see CMakeLists.txt).
    $manifest = Join-Path $art ("VST3\" + $p.name + ".vst3\Contents\Resources\moduleinfo.json")
    if (Test-Path -LiteralPath $manifest) { Fail "the bundle must not have a moduleinfo.json: $manifest" }
    $files = @(
        (Join-Path $art ("VST3\" + $p.name + ".vst3\Contents\x86_64-win\" + $p.name + ".vst3")),
        (Join-Path $art ("CLAP\" + $p.name + ".clap"))
    )
    if ($p.id -eq "suite") {
        $files += (Join-Path $art ("Standalone\" + $p.name + ".exe")), $bridgeExe
    }
    foreach ($f in $files) {
        if (-not (Test-Path -LiteralPath $f)) { Fail "not built: $f" }
        $imports = dumpbin /dependents $f
        if ($LASTEXITCODE -ne 0) { Fail "dumpbin on $f" }
        if ($imports -match "MSVCP140|VCRUNTIME140") { $failedRuntime += $f }
    }
}
if ($failedRuntime) { Fail ("these need the Visual C++ runtime:`n  " + ($failedRuntime -join "`n  ")) }
Write-Host "Runtime check passed: no packaged binary imports MSVCP140 or VCRUNTIME140."

#------------------------------------------------------------------------------
# Plain-language text. The same words go in the installer's last page and in the zip, where it matters most.
function Quick-Start-Text ($p) {
    $presets = if ($p.id -eq "dither") { "Put it last, after every other plugin, and use it only when you export at a lower bit depth." }
               else { "Your presets are shared with PureSheen Dynamics: a preset saved for this module in`none shows up in the other." }
    @"
$($p.name.ToUpper()) - QUICK START
$('=' * ($p.name.Length + 14))

$($p.name) is $($p.description). It is one module of PureSheen Dynamics as a
plugin of its own.

In FL Studio:
1. Options > Manage plugins > "Find installed plugins" (or "Start scan").
2. Open the Mixer, select a track and add $($p.name) to a free effect slot.
   Pick the VST3 version.

$presets

The "?" button in the top-right corner of the plugin explains everything.
"@
}

function How-To-Install-Text ($p) {
    $claude = if ($p.id -ne "suite") { "" } else { @"

Claude connector (optional, only if you work with an AI assistant)
The folder "Claude connector (optional)" holds PureSheenBridge.exe, the one program in
this zip. You only need it to let an AI assistant control the plugin, and you can leave it
out. To use it, copy it to %APPDATA%\PureSheen Dynamics, then in the plugin use Options >
Claude: turn on "Allow Claude to connect" and copy the setup for your Claude app. It
is an ordinary MCP server, so programs other than Claude (Cursor, Windsurf, Codex CLI,
Gemini CLI, ...) can drive the plugin the same way. What it can change, and how the
connection is guarded, is written down in docs/claude-connector.md in the source (the link
is at the end of this file).

"@ }
    @"
$($p.name) $version - install by hand
$('=' * ($p.name.Length + $version.Length + 19))

These are plain files. Nothing here runs by itself, and you do not need anything
else on the PC.

First: close FL Studio. If Windows blocked the zip you downloaded, right-click the
zip, choose Properties, tick "Unblock", click OK, and unpack it again.

VST3 (use this one in FL Studio)
Copy the whole folder "$($p.name).vst3" (the folder, not just the file inside it)
to one of these:

  A. C:\Program Files\Common Files\VST3
     FL Studio looks there by itself. Windows asks for administrator rights.

  B. Any folder you like, with no administrator rights needed. Then add that folder
     in FL Studio: Options > Manage plugins > Plugin search paths.

Then in FL Studio: Options > Manage plugins > "Find installed plugins" (or "Start
scan"). The plugin appears as $($p.name).

CLAP (only if your DAW uses CLAP)
Copy "$($p.name).clap" to C:\Program Files\Common Files\CLAP (administrator rights
again), or to a folder your DAW scans.

To update it, delete the old "$($p.name).vst3" folder first, then copy the new one.
To remove it, delete what you copied.
$claude

Licence
This is free software under the GNU AGPL v3, with no warranty: see LICENSE.txt and
THIRD-PARTY-NOTICES.txt. You have the right to its source code: $sourceNote.
"@
}

function Write-Text ([string] $path, [string] $text) {
    $text = ($text -replace "`r?`n", "`r`n") + "`r`n"
    if ($text -match "[^\x00-\x7F]") { Fail "non-ASCII text for $path" }
    [System.IO.File]::WriteAllText($path, $text, (New-Object System.Text.ASCIIEncoding))
}

#------------------------------------------------------------------------------
# Package
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
New-Item -ItemType Directory -Force -Path $distDir | Out-Null
$extraIscc = @()
if ($TestRoot) { $extraIscc += "/DTestRoot=$TestRoot" }
$separatePackages = if ($CompleteOnly) { @() } else { $products }

foreach ($p in $separatePackages) {
    $name = $p.name
    $fileName = $name -replace " ", "-"
    $art = Join-Path $buildDir ((Target-Of $p) + "_artefacts\Release")
    $vst3 = Join-Path $art "VST3\$name.vst3"
    $clap = Join-Path $art "CLAP\$name.clap"
    Write-Host "Packaging $name ..."

    # The installer
    if ($p.id -eq "suite") {
        if (Test-Path -LiteralPath $payloadRoot) {
            Get-ChildItem -LiteralPath $payloadRoot -Directory | Where-Object { @("VST3", "CLAP", "Standalone", "Bridge") -contains $_.Name } |
                Remove-Item -Recurse -Force
        }
        foreach ($d in "VST3", "CLAP", "Standalone", "Bridge") { New-Item -ItemType Directory -Force -Path (Join-Path $payloadRoot $d) | Out-Null }
        Copy-Item -LiteralPath $vst3 -Destination (Join-Path $payloadRoot "VST3") -Recurse
        Copy-Item -LiteralPath $clap -Destination (Join-Path $payloadRoot "CLAP")
        Copy-Item -LiteralPath (Join-Path $art "Standalone\$name.exe") -Destination (Join-Path $payloadRoot "Standalone")
        Copy-Item -LiteralPath $bridgeExe -Destination (Join-Path $payloadRoot "Bridge")
        Run "installer of $name" { & $iscc /Q "/DAppVersion=$version" @extraIscc (Join-Path $root "installer\PureSheen.iss") }
    }
    else {
        $payload = Join-Path $payloadRoot $p.id
        if (Test-Path -LiteralPath $payload) { Remove-Item -LiteralPath $payload -Recurse -Force }
        foreach ($d in "VST3", "CLAP") { New-Item -ItemType Directory -Force -Path (Join-Path $payload $d) | Out-Null }
        Copy-Item -LiteralPath $vst3 -Destination (Join-Path $payload "VST3") -Recurse
        Copy-Item -LiteralPath $clap -Destination (Join-Path $payload "CLAP")
        Write-Text (Join-Path $payload "QuickStart.txt") (Quick-Start-Text $p)
        Run "installer of $name" {
            & $iscc /Q "/DAppName=$name" "/DAppVersion=$version" "/DAppGuid=$($p.installer_guid)" "/DPayload=payload\$($p.id)" `
                "/DOutputName=$fileName-Setup-$version" "/DDescription=$($p.description)" @extraIscc (Join-Path $root "installer\PureSheenSingle.iss")
        }
    }
    if ($TestRoot) { continue }
    if (-not (Test-Path -LiteralPath (Join-Path $distDir "$fileName-Setup-$version.exe"))) { Fail "no installer for $name" }

    # The zip: entry names with forward slashes, so every unpacker keeps the folder.
    $zipPath = Join-Path $distDir "$fileName-$version-Manual.zip"
    if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
    $textPath = Join-Path $env:TEMP ("puresheen-howto-" + [guid]::NewGuid().ToString() + ".txt")
    Write-Text $textPath (How-To-Install-Text $p)
    $zip = [System.IO.Compression.ZipFile]::Open($zipPath, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($f in Get-ChildItem -LiteralPath $vst3 -Recurse -File) {
            $relative = $f.FullName.Substring($vst3.Length).TrimStart("\") -replace "\\", "/"
            [void] [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $f.FullName, "$name.vst3/$relative", [System.IO.Compression.CompressionLevel]::Optimal)
        }
        [void] [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $clap, "$name.clap", [System.IO.Compression.CompressionLevel]::Optimal)
        if ($p.id -eq "suite") {
            [void] [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $bridgeExe, "Claude connector (optional)/PureSheenBridge.exe", [System.IO.Compression.CompressionLevel]::Optimal)
        }
        [void] [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $textPath, "How to install.txt", [System.IO.Compression.CompressionLevel]::Optimal)
        [void] [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, (Join-Path $root "LICENSE"), "LICENSE.txt", [System.IO.Compression.CompressionLevel]::Optimal)
        [void] [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, (Join-Path $root "installer\THIRD-PARTY-NOTICES.txt"), "THIRD-PARTY-NOTICES.txt", [System.IO.Compression.CompressionLevel]::Optimal)
    }
    finally {
        $zip.Dispose()
        Remove-Item -LiteralPath $textPath -Force
    }
}

#------------------------------------------------------------------------------
# The all-in-one installer: installer\PureSheenComplete.iss plus this list of what is in it.
if (-not $Only) {
    Write-Host "Packaging PureSheen Complete ..."
    $root64 = '{#PluginRoot}'
    $components = @(); $files = @(); $installDelete = @(); $uninstallDelete = @(); $takeOver = @()
    foreach ($p in $products) {
        $name = $p.name
        $art = Join-Path $buildDir ((Target-Of $p) + "_artefacts\Release")
        $component = if ($p.id -eq "suite") { "suite" } else { "modules\" + $p.id }
        if ($p.id -ne "suite") {
            $components += "Name: `"$component`"; Description: `"$name - $($p.description)`"; Types: full"
        }
        $files += "Source: `"$art\VST3\$name.vst3\*`"; DestDir: `"$root64\VST3\$name.vst3`"; Components: $component; Flags: ignoreversion recursesubdirs createallsubdirs"
        $files += "Source: `"$art\CLAP\$name.clap`"; DestDir: `"$root64\CLAP`"; Components: $component and clap; Flags: ignoreversion"
        $installDelete += "Type: filesandordirs; Name: `"$root64\VST3\$name.vst3`"; Check: CleanVst3('$component')"
        $installDelete += "Type: files; Name: `"$root64\CLAP\$name.clap`"; Check: DropClap('$component')"
        $uninstallDelete += "Type: dirifempty; Name: `"$root64\VST3\$name.vst3`""
        $takeOver += "  TakeOver('$component', '$($p.installer_guid)');"
    }
    $suiteArt = Join-Path $buildDir "PureSheen_artefacts\Release"
    $files += "Source: `"$suiteArt\Standalone\PureSheen Dynamics.exe`"; DestDir: `"{app}`"; Components: suite\standalone; Flags: ignoreversion"
    $files += "Source: `"$bridgeExe`"; DestDir: `"{app}`"; Components: suite\claude; Flags: ignoreversion"
    $installDelete += "Type: files; Name: `"{app}\PureSheen Dynamics.exe`"; Check: DropApp('suite\standalone')"
    $installDelete += "Type: files; Name: `"{app}\PureSheenBridge.exe`"; Check: DropApp('suite\claude')"

    $productsFile = Join-Path $payloadRoot "complete-products.iss"
    New-Item -ItemType Directory -Force -Path $payloadRoot | Out-Null
    Write-Text $productsFile ((@("[Components]") + $components + "" + "[Files]" + $files + "" + "[InstallDelete]" + $installDelete + "" +
        "[UninstallDelete]" + $uninstallDelete + "" + "[Code]" + "procedure TakeOverAll();" + "begin" + $takeOver + "end;") -join "`n")
    Run "the all-in-one installer" {
        & $iscc /Q "/DAppVersion=$version" "/DProductsFile=$productsFile" @extraIscc (Join-Path $root "installer\PureSheenComplete.iss")
    }
    if (-not $TestRoot -and -not (Test-Path -LiteralPath (Join-Path $distDir "PureSheen-Complete-Setup-$version.exe"))) { Fail "no all-in-one installer" }
}

if (-not $TestRoot) {
    Write-Host ""
    Write-Host "Ready in $distDir :"
    $ready = @()
    foreach ($p in $separatePackages) {
        $fileName = $p.name -replace " ", "-"
        $ready += "$fileName-Setup-$version.exe", "$fileName-$version-Manual.zip"
    }
    if (-not $Only) { $ready += "PureSheen-Complete-Setup-$version.exe" }
    foreach ($f in $ready) {
        $item = Get-Item -LiteralPath (Join-Path $distDir $f)
        Write-Host ("  {0,-50} {1,6:N1} MB" -f $f, ($item.Length / 1MB))
    }
}
