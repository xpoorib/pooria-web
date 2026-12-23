use WebApp.
use Files.
use "board".

WebApp.run(board.build(Files.env_or("DATA_DIR", ".") + "/board.pdb")).
