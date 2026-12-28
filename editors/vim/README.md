# Zerg in Vim

Syntax highlighting of `.zg` files, and `zerg fmt` on save, for Vim and Neovim. The syntax follows
[`GRAMMAR`](../../GRAMMAR); change both together.

`make install` copies it as a package to each of the two editors that it finds:

| Editor | Folder                                          |
| ------ | ----------------------------------------------- |
| Vim    | `~/.vim/pack/zerg/start/zerg`                   |
| Neovim | `~/.local/share/nvim/site/pack/zerg/start/zerg` |

Vim also needs `syntax on` and `filetype on` in its `vimrc`. Neovim has both by default.

## Format on save

Saving a whole buffer to a `.zg` file first writes it in [the one style](../../docs/format.md), with the `zerg` in
`PATH`. The file is then what `zerg fmt` makes of it.

- Each line then ends with `\n`, also in a file that had `\r\n`.
- The cursor stays at the same code, and one undo takes the format back.
- When `zerg fmt` refuses the source, the file is saved as it is, and the first line of the error is shown:
  `main.zg:3:5: ...`. `:messages` shows it again.
- Without `zerg` in `PATH`, the file is saved as it is. A message says so once, until the editor starts again.

`:noautocmd w` saves without the format. `make vim` tests all this in both editors.
