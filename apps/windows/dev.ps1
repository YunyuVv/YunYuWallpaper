param([ValidateSet('restore','build','test','live','video','publish','run')][string]$Task = 'build')
$ErrorActionPreference = 'Stop'
$tools = Join-Path $PSScriptRoot 'build'
# Keep the SDK selected by setup-dotnet or PATH unless a local SDK exists.
if (Test-Path -LiteralPath "$tools\dotnet\dotnet.exe" -PathType Leaf) {
    $env:DOTNET_ROOT = "$tools\dotnet"
    $env:PATH = "$env:DOTNET_ROOT;$env:PATH"
}
$env:DOTNET_CLI_HOME = "$tools\cli"
$env:DOTNET_ADD_GLOBAL_TOOLS_TO_PATH = 'false'
$env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
$env:DOTNET_NOLOGO = '1'
$env:DOTNET_GENERATE_ASPNET_CERTIFICATE = 'false'
$env:DOTNET_CLI_WORKLOAD_UPDATE_NOTIFY_DISABLE = 'true'
$env:NUGET_PACKAGES = "$tools\packages"
$env:NUGET_HTTP_CACHE_PATH = "$tools\http"
$env:NUGET_PLUGINS_CACHE_PATH = "$tools\plugins"
$env:TEMP = $env:TMP = (New-Item "$tools\temp" -ItemType Directory -Force).FullName
Push-Location $PSScriptRoot
try {
    $project = 'YunYu\YunYu.csproj'
    switch ($Task) {
        restore { dotnet restore $project }
        build { dotnet build $project -c Release }
        test { dotnet run --project Checks -c Release }
        live { dotnet run --project Checks -c Release -- --live }
        video { dotnet run --project Checks -c Release -- --video }
        publish { dotnet publish $project -c Release -o "$tools\win-x64" }
        run { dotnet run --project $project -c Release }
    }
    if ($LASTEXITCODE -ne 0) { throw "dotnet $Task failed ($LASTEXITCODE)" }
} finally { Pop-Location }
