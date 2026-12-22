$nvim = if ($env:NVIMRC_TUNER_NVIM) { $env:NVIMRC_TUNER_NVIM } else { "nvim" }
& $nvim -l (Join-Path $PSScriptRoot "lua\nvimrc_tuner\cli.lua") @args
exit $LASTEXITCODE
