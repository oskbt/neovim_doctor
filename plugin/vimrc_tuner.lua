if vim.g.loaded_vimrc_tuner or vim.fn.has('nvim-0.12') == 0 then
  return
end
vim.g.loaded_vimrc_tuner = true

vim.api.nvim_create_user_command('VimrcTuner', function(a)
  require('vimrc_tuner').run(a.fargs)
end, {
  nargs = '*',
  desc = 'Check what works with your vimrc',
  complete = function(...)
    return require('vimrc_tuner').complete(...)
  end,
})
