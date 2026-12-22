if vim.g.loaded_neovim_doctor or vim.fn.has('nvim-0.12') == 0 then
  return
end
vim.g.loaded_neovim_doctor = true

vim.api.nvim_create_user_command('NeovimDoctor', function(a)
  require('neovim_doctor').run(a.fargs)
end, {
  nargs = '*',
  desc = 'Check what works with your vimrc',
  complete = function(...)
    return require('neovim_doctor').complete(...)
  end,
})
