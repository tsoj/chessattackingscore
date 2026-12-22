import std/[algorithm, math, os, parseopt, sequtils, strformat, strutils, sugar, tables]
import nimchess
import core, model

export nimchess, core, model

const helpText = """
A tool to analyze PGNs and score players for attacking style

Usage: chessattackingscore [options]

Options:
  --pgn=PATH              Path to the PGN file (required)
  --player=NAME           Name of a specific player to analyze (default: all players)
  --games=N               Maximum number of games to process
  --min_games=N           Minimum games for a player to be included (default: 10)
  --min_rating=N          Minimum rating for the lower-rated player (default: 0)
  --top_n=N               Number of top/bottom games to display (default: 1)
  --event_filter=TYPE     Filter games by event types (can be used multiple times)
  --losses                Include games where the player lost (default: only wins)
  --draws                 Include games where the player drew (default: only wins)
  --win_pgn=PATH          Path to save PGNs of aggressive won games
  --loss_pgn=PATH         Path to save PGNs of aggressive lost games
  --draw_pgn=PATH         Path to save PGNs of aggressive drawn games
  --win_threshold=N       Score threshold (0.0 - 1.0) for won games (default: 0.7)
  --loss_threshold=N      Score threshold (0.0 - 1.0) for lost games (default: 0.7)
  --draw_threshold=N      Score threshold (0.0 - 1.0) for drawn games (default: 0.7)
  --help, -h              Show this help message

Examples:
  chessattackingscore --pgn=games.pgn --player="Magnus Carlsen"
  chessattackingscore --pgn=games.pgn --min_rating=2400 --top_n=5
  chessattackingscore --pgn=games.pgn --win_pgn=aggressive_wins.pgn --win_threshold=0.8
"""

type
  Args = object
    pgnPath: string
    player: string
    maxGames = int.high
    minGames = 10
    minRating = 0
    topN = 1
    eventFilters: seq[string]
    includedResults = {Win}
    outputPaths: array[GameResult, string]
    thresholds: array[GameResult, float] = [0.7, 0.7, 0.7, 0.7]

  ScoredGame = object
    game: Game
    player: string
    result: GameResult
    score: float

proc parseArgs(): Args =
  result = Args()
  for kind, key, val in getopt():
    if kind == cmdArgument:
      raise newException(ValueError, "Unexpected argument: " & key)

    case key.replace('-', '_')
    of "pgn":
      result.pgnPath = val
    of "player":
      result.player = val
    of "games":
      result.maxGames = val.parseInt
    of "min_games":
      result.minGames = val.parseInt
    of "min_rating":
      result.minRating = val.parseInt
    of "top_n":
      result.topN = val.parseInt
    of "event_filter":
      result.eventFilters.add val.toLowerAscii
    of "losses":
      result.includedResults.incl Loss
    of "draws":
      result.includedResults.incl Draw
    of "win_pgn", "output_pgn": # output_pgn is the old name
      result.outputPaths[Win] = val
    of "loss_pgn":
      result.outputPaths[Loss] = val
    of "draw_pgn":
      result.outputPaths[Draw] = val
    of "win_threshold":
      result.thresholds[Win] = val.parseFloat
    of "loss_threshold":
      result.thresholds[Loss] = val.parseFloat
    of "draw_threshold":
      result.thresholds[Draw] = val.parseFloat
    of "save_threshold": # old option that applies to all results
      for threshold in result.thresholds.mitems:
        threshold = val.parseFloat
    of "help", "h":
      echo helpText
      quit(0)
    else:
      raise newException(ValueError, "Unknown option: " & key)

  if result.pgnPath.len == 0:
    raise
      newException(ValueError, "--pgn is required, use --help for usage information")
  if not fileExists(result.pgnPath):
    raise newException(ValueError, "File doesn't exist: " & result.pgnPath)
  for path in result.outputPaths:
    if path.len > 0 and fileExists(path):
      raise newException(ValueError, "File already exists: " & path)

proc scoreGames(args: Args): seq[ScoredGame] =
  ## Also saves the games that are aggressive enough to the output files.
  var numProcessed, numFilteredByRating, numSaved = 0

  for game in readPgnFileIter(args.pgnPath):
    if numProcessed >= args.maxGames:
      echo "Reached game limit of ", args.maxGames
      break

    let event = game.headers.getOrDefault("Event").toLowerAscii
    if not game.shouldIncludeGame or
        (args.eventFilters.len > 0 and not args.eventFilters.anyIt(it in event)):
      continue
    if not game.hasMinRating(args.minRating):
      inc numFilteredByRating
      continue

    for player in [white, black]:
      let
        name = game.playerName(player)
        gameResult = game.resultFor(player)
        outputPath = args.outputPaths[gameResult]
        isIncluded = gameResult in args.includedResults
      if (args.player.len > 0 and name != args.player) or
          not (isIncluded or outputPath.len > 0):
        continue

      let score = game.attackingScore(player, attackingModel)
      if outputPath.len > 0 and score >= args.thresholds[gameResult]:
        game.appendToPgn(score, player, outputPath)
        inc numSaved
      if isIncluded:
        result.add ScoredGame(
          game: game, player: name, result: gameResult, score: score
        )

    inc numProcessed
    if numProcessed mod 1000 == 0:
      stdout.write(&"\rProcessed {numProcessed} games...")
      stdout.flushFile()

  echo "\n--- Analysis Complete ---"
  if numFilteredByRating > 0:
    echo "Filtered out ", numFilteredByRating, " games due to rating requirements."
  if numSaved > 0:
    echo "Total games saved to PGN files: ", numSaved

proc printGames(title: string, games: openArray[ScoredGame]) =
  echo &"\n--- Top {games.len} {title} Games ---"
  for scored in games:
    let site = scored.game.headers.getOrDefault("Site", "?")
    echo "-".repeat(50)
    echo fmt"Score: {scored.score:.2f} - {site} - {scored.player}"
    echo fmt"White: {scored.game.playerName(white)}, Black: {scored.game.playerName(black)}"
    echo scored.game.toPgnString

proc printRanking(games: seq[ScoredGame], minGames: int) =
  type PlayerStats = object
    name: string
    scores: seq[float]
    results: CountTable[GameResult]

  func mean(stats: PlayerStats): float =
    stats.scores.sum / stats.scores.len.float

  func stdDev(stats: PlayerStats): float =
    let mean = stats.mean
    sqrt(stats.scores.mapIt((it - mean) ^ 2).sum / max(1, stats.scores.len - 1).float)

  var statsByName: Table[string, PlayerStats]
  for scored in games:
    let stats =
      addr statsByName.mgetOrPut(scored.player, PlayerStats(name: scored.player))
    stats.scores.add scored.score
    stats.results.inc scored.result

  let ranking =
    statsByName.values.toSeq.filterIt(it.scores.len >= minGames).sortedByIt(-it.mean)
  if ranking.len == 0:
    echo "No players found with at least ", minGames, " games."
    return

  echo &"\nAttacking ranking for {ranking.len} players with at least {minGames} games:"
  echo "-".repeat(110)
  echo fmt"""{"Rank":<5} {"Player":<30} {"Agg. Score":<15} {"StdDev":<15} {"Games":<10} Record (W/D/L)"""
  echo "-".repeat(110)
  for i, stats in ranking:
    let record = [Win, Draw, Loss].mapIt($stats.results.getOrDefault(it)).join(" / ")
    echo fmt"{i + 1:<5} {stats.name:<30} {stats.mean:<15.4f} {stats.stdDev:<15.4f} {stats.scores.len:<10} {record}"

proc main() =
  let args =
    try:
      parseArgs()
    except ValueError as e:
      quit("Error: " & e.msg)

  var games = args.scoreGames
  games.sort((a, b) => cmp(b.score, a.score))
  if games.len == 0:
    echo "No matching games found"
    return

  let numShown = min(args.topN, games.len)
  printGames("Most Aggressive", games[0 ..< numShown])
  printGames("Least Aggressive", games[^numShown .. ^1].reversed)

  if args.player.len > 0:
    let mean = games.mapIt(it.score).sum / games.len.float
    echo &"\nOverall Stats for {games.len} games:"
    echo fmt"Average Attacking Score: {mean:.4f} (from 0 to 1)"
  else:
    printRanking(games, args.minGames)

when isMainModule:
  main()
