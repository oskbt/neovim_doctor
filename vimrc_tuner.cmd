@echo off
setlocal
if not defined VIMRC_TUNER_NVIM set "VIMRC_TUNER_NVIM=nvim"
"%VIMRC_TUNER_NVIM%" -l "%~dp0lua\vimrc_tuner\cli.lua" %*
