$nvim = if ($env:NEOVIM_DOCTOR_NVIM) { $env:NEOVIM_DOCTOR_NVIM } else { "nvim" }
& $nvim -l (Join-Path $PSScriptRoot "lua\neovim_doctor\cli.lua") @args
exit $LASTEXITCODE
