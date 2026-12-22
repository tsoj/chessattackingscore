import std/[strutils, options, strformat]
import nimchess

type GameResult* = enum
  Unfinished
  Loss
  Draw
  Win

func resultForPlayer*(game: Game, playerName: string): GameResult =
  let playerColor =
    if game.headers.getOrDefault("White") == playerName: white else: black

  case game.headers.getOrDefault("Result")
  of "1/2-1/2":
    Draw
  of "1-0":
    if playerColor == white: Win else: Loss
  of "0-1":
    if playerColor == black: Win else: Loss
  else:
    Unfinished

func getWinner*(game: Game): Option[string] =
  let res = game.headers.getOrDefault("Result")
  if res == "1-0":
    return some(game.headers.getOrDefault("White", "?"))
  elif res == "0-1":
    return some(game.headers.getOrDefault("Black", "?"))
  return none(string)

func hasMinRating*(game: Game, minRating: int): bool =
  ## Checks that both players are rated at least `minRating`.
  if minRating <= 0:
    return true
  try:
    let
      whiteElo = parseInt(game.headers.getOrDefault("WhiteElo", "0"))
      blackElo = parseInt(game.headers.getOrDefault("BlackElo", "0"))
    min(whiteElo, blackElo) >= minRating
  except ValueError:
    false

func shouldIncludeGame*(game: Game, eventFilter: seq[string] = @[]): bool =
  # Apply event filter if specified
  if eventFilter.len > 0:
    let event = game.headers.getOrDefault("Event", "").toLower()
    var found = false
    for filter in eventFilter:
      if filter.toLower() in event:
        found = true
        break
    if not found:
      return false

  # Check player names
  let
    termination = game.headers.getOrDefault("Termination", "").toLower()
    whitePlayer = game.headers.getOrDefault("White", "?")
    blackPlayer = game.headers.getOrDefault("Black", "?")

  if "time forfeit" in termination:
    return false

  if "?" in [whitePlayer, blackPlayer]:
    return false

  return true

proc writeGameToPgn*(game: Game, score: float, player: string, path: string) =
  let f = open(path, fmAppend)
  defer:
    f.close()

  var gameWithNewHeaders = game
  gameWithNewHeaders.headers["AttackingPlayer"] = player
  gameWithNewHeaders.headers["AttackingScore"] = fmt"{score:.6f}"

  f.writeLine gameWithNewHeaders.toPgnString
  f.writeLine("")
