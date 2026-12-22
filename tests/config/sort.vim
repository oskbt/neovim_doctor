" シェルは動くが、sort だけが返事をしない
let $PATH = expand('<sfile>:p:h:h') .. '/hang' .. (has('win32') ? ';' : ':') .. $PATH
