param([string]$SourceDirectory = (Join-Path $PSScriptRoot '../native-cache/llama.cpp'))
$ErrorActionPreference = 'Stop'
& python (Join-Path $PSScriptRoot 'build_llama_ui.py') $SourceDirectory
if ($LASTEXITCODE -ne 0) { throw 'Pinned llama.cpp UI build failed.' }
