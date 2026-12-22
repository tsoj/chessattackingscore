# Package

version = "0.3.0"
author = "Jost Triller"
description = "A tool to analyze PGNs and score players for attacking style"
license = "MIT"
srcDir = "src"
installExt = @["nim"]
bin = @["chessattackingscore"]

requires "nim >= 2.2.4"
requires "nimchess >= 0.10.3"

task downloadData, "Download over-the-board games that are needed for calcParams":
  exec "scripts/download_otb_games.sh"

task calcParams, "Calculate the model parameters from the PGN files":
  exec "nimble setup" # makes nim use the dependency versions from this file
  exec "nim r src/tuneweights.nim"
