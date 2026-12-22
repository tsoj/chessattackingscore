import std/[options, strformat, strutils]
import nimchess

type GameResult* = enum
  Unfinished
  Loss
  Draw
  Win

func playerName*(game: Game, player: Color): string =
  game.headers.getOrDefault(if player == white: "White" else: "Black", "?")

func winner*(game: Game): Option[Color] =
  case game.headers.getOrDefault("Result")
  of "1-0":
    some white
  of "0-1":
    some black
  else:
    none Color

func resultFor*(game: Game, player: Color): GameResult =
  if game.winner.isSome:
    if game.winner.get == player: Win else: Loss
  elif game.headers.getOrDefault("Result") == "1/2-1/2":
    Draw
  else:
    Unfinished

func hasMinRating*(game: Game, minRating: int): bool =
  ## Checks that both players are rated at least `minRating`.
  ## Missing or invalid ratings count as 0.
  for header in ["WhiteElo", "BlackElo"]:
    let rating =
      try:
        game.headers.getOrDefault(header, "0").parseInt
      except ValueError:
        0
    if rating < minRating:
      return false
  true

func shouldIncludeGame*(game: Game): bool =
  ## Excludes games that were lost on time, that have unknown players, or in which
  ## not both players made a move.
  for player in [white, black]:
    if game.playerName(player).strip in ["", "?"]:
      return false
  "time forfeit" notin game.headers.getOrDefault("Termination").toLowerAscii and
    game.annotatedMoves.len >= 2

proc appendToPgn*(game: Game, score: float, player: Color, path: string) =
  var game = game
  game.headers["AttackingPlayer"] = game.playerName(player)
  game.headers["AttackingScore"] = fmt"{score:.6f}"

  let file = open(path, fmAppend)
  defer:
    file.close()
  file.writeLine game.toPgnString & "\n"
