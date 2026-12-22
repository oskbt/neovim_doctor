" Windows で sh 系のシェルを使う設定
let &shell = '"' .. $DOCTOR_TEST_BASH .. '"'
set shellcmdflag=-c shellxquote= shellquote= shellpipe=2>&1\|tee shellredir=>%s\ 2>&1
