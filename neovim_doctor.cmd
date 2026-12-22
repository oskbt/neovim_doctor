@echo off
setlocal
if not defined NEOVIM_DOCTOR_NVIM set "NEOVIM_DOCTOR_NVIM=nvim"
"%NEOVIM_DOCTOR_NVIM%" -l "%~dp0lua\neovim_doctor\cli.lua" %*
