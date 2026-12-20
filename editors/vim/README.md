# Zerg in Vim

Syntax highlighting of `.zg` files, for Vim and Neovim. It follows [`GRAMMAR`](../../GRAMMAR); change both together.

`make install` copies it as a package to each of the two editors that it finds:

| Editor | Folder                                          |
| ------ | ----------------------------------------------- |
| Vim    | `~/.vim/pack/zerg/start/zerg`                   |
| Neovim | `~/.local/share/nvim/site/pack/zerg/start/zerg` |

Vim also needs `syntax on` and `filetype on` in its `vimrc`. Neovim has both by default.
