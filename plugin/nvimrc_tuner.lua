if vim.g.loaded_nvimrc_tuner or vim.fn.has('nvim-0.12') == 0 then
  return
end
vim.g.loaded_nvimrc_tuner = true

vim.api.nvim_create_user_command('NvimrcTuner', function(a)
  require('nvimrc_tuner').run(a.fargs)
end, {
  nargs = '*',
  desc = 'Check what works with your vimrc',
  complete = function(...)
    return require('nvimrc_tuner').complete(...)
  end,
})
