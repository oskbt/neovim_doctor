$nvim = if ($env:VIMRC_TUNER_NVIM) { $env:VIMRC_TUNER_NVIM } else { "nvim" }
& $nvim -l (Join-Path $PSScriptRoot "lua\vimrc_tuner\cli.lua") @args
exit $LASTEXITCODE
