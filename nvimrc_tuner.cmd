@echo off
setlocal
if not defined NVIMRC_TUNER_NVIM set "NVIMRC_TUNER_NVIM=nvim"
"%NVIMRC_TUNER_NVIM%" -l "%~dp0lua\nvimrc_tuner\cli.lua" %*
