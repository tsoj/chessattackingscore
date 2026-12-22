## Calculates the model parameters from the games in `data/` and writes them to `src/model.nim`.

import std/[algorithm, math, options, os, sequtils, sets, strformat, strutils, tables]
import nimchess
import core

const
  modelPath = "src/model.nim"
  onlineGamesDir = "data/non_attacking_games"
  otbGamesDir = "data/otb_games"
  attackingGamesDir = "data/attacking_games"

  attackingTarget = 1.0
  normalTarget = 0.5

  # The test games are only used to measure how well the features work for unknown players
  # and collections. Don't use the test results to choose features, otherwise they stop
  # being a fair measurement.
  testPlayers = [
    "blackburne", "caruana", "euwe", "gelfand", "ivanchuk", "kamsky", "karjakin",
    "lasker", "mamedyarov", "morozevich", "nakamura", "short", "steinitz", "tarrasch",
  ]
  testCollections = [
    "Attacking Manual 1 Jacob Aagaard.pgn",
    "Best Attacking games book by Naidistsch.pgn",
    "attacking masterpieces and related.pgn",
  ]
  onlineTestInterval = 5

  numFeatures = AttackingFeature.high.ord + 1
  numParams = numFeatures + 1 # including the bias

type
  WonGame = object
    values: FeatureValues
    winner: string
    numPlies: int
    isTest: bool

  Params = array[numParams, float]

# --- Loading Games ---
func surname(name: string): string =
  ## Handles both "Mikhail Tal" and "Tal, Mikhail".
  if ',' in name:
    name.split(',')[0].strip.toLowerAscii
  else:
    name.splitWhitespace[^1].toLowerAscii

func gameKey(game: Game): string =
  ## The same game sometimes has a different ending in another collection, so only the
  ## beginning is used to find duplicates.
  let moves = game.moves
  game.startPosition.fen & $moves[0 ..< min(40, moves.len)]

func hasTestPlayer(game: Game): bool =
  [white, black].anyIt(game.playerName(it).surname in testPlayers)

iterator wonGames(folder: string): (string, Game) =
  let paths = toSeq(walkFiles(folder / "*.pgn")).sorted
  doAssert paths.len > 0, "No PGN files in " & folder
  for path in paths:
    for game in readPgnFileIter(path):
      if game.shouldIncludeGame and game.winner.isSome:
        yield (path.extractFilename, game)

func toWonGame(game: Game, isTest: bool): WonGame =
  let winner = game.winner.get
  WonGame(
    values: game.featureValues(winner),
    winner: game.playerName(winner).surname,
    numPlies: game.moves.len,
    isTest: isTest,
  )

proc loadAttackingGames(): OrderedTable[string, WonGame] =
  for collection in testCollections:
    doAssert fileExists(attackingGamesDir / collection), collection & " is missing"

  for (collection, game) in wonGames(attackingGamesDir):
    let
      key = game.gameKey
      isTest = collection in testCollections or game.hasTestPlayer
    if key in result:
      result[key].isTest = result[key].isTest or isTest
    else:
      result[key] = game.toWonGame(isTest)

proc loadNormalGames(
    folder: string,
    attackingGames: OrderedTable[string, WonGame],
    isTest: proc(game: Game, index: int): bool,
): seq[WonGame] =
  var seenGames: HashSet[string]
  for (_, game) in wonGames(folder):
    let key = game.gameKey
    if key notin attackingGames and not seenGames.containsOrIncl(key):
      result.add game.toWonGame(isTest(game, result.len))

# --- Training ---
func dot(a, b: Params): float =
  for i in 0 ..< numParams:
    result += a[i] * b[i]

func sigmoid(x: float): float =
  1.0 / (1.0 + exp(-x))

func solve(matrix: array[numParams, Params], vector: Params): Params =
  ## Solves `matrix * result = vector` using Gaussian elimination.
  var
    m = matrix
    v = vector
  for col in 0 ..< numParams:
    let pivot = (col ..< numParams).toSeq.sortedByIt(-abs(m[it][col]))[0]
    swap m[col], m[pivot]
    swap v[col], v[pivot]
    doAssert abs(m[col][col]) > 1e-12, "A feature is redundant"
    for row in col + 1 ..< numParams:
      let factor = m[row][col] / m[col][col]
      for i in col ..< numParams:
        m[row][i] -= factor * m[col][i]
      v[row] -= factor * v[col]
  for row in countdown(numParams - 1, 0):
    result[row] = v[row]
    for i in row + 1 ..< numParams:
      result[row] -= m[row][i] * result[i]
    result[row] /= m[row][row]

func calibratedBias(params: Params, normalInputs: seq[Params]): float =
  ## The bias for which the mean prediction for normal games is `normalTarget`.
  var
    params = params
    lower = -50.0
    upper = 50.0
  for _ in 0 ..< 50:
    params[^1] = (lower + upper) / 2
    if normalInputs.mapIt(sigmoid(params.dot it)).sum <
        normalTarget * normalInputs.len.float:
      lower = params[^1]
    else:
      upper = params[^1]
  params[^1]

func train(normalGames, attackingGames: seq[WonGame]): Model =
  ## Logistic regression using Newton's method. Both classes have the same total weight.
  for feature in AttackingFeature:
    let
      values = normalGames.mapIt(it.values[feature])
      mean = values.sum / values.len.float
      variance = values.mapIt((it - mean) ^ 2).sum / values.len.float
    doAssert variance > 0, $feature & " is constant"
    result.params[feature] = (mean: mean, std: sqrt(variance), weight: 0.0)

  func toInputs(games: seq[WonGame], model: Model): seq[Params] =
    for game in games:
      var input: Params
      for feature, value in game.values.normalized(model):
        input[feature.ord] = value
      input[^1] = 1.0
      result.add input

  let
    normalInputs = normalGames.toInputs(result)
    attackingInputs = attackingGames.toInputs(result)
  var params: Params

  for _ in 0 ..< 15:
    var
      gradient: Params
      hessian: array[numParams, Params]
    for (inputs, target) in [
      (normalInputs, normalTarget), (attackingInputs, attackingTarget)
    ]:
      for input in inputs:
        let
          prediction = sigmoid(params.dot input)
          error = (prediction - target) / inputs.len.float
          curvature = prediction * (1.0 - prediction) / inputs.len.float
        for i in 0 ..< numParams:
          gradient[i] += error * input[i]
          for j in 0 ..< numParams:
            hessian[i][j] += curvature * input[i] * input[j]

    let step = solve(hessian, gradient)
    for i in 0 ..< numParams:
      params[i] -= step[i]

  for feature in AttackingFeature:
    result.params[feature].weight = params[feature.ord]
  result.bias = params.calibratedBias(normalInputs)

# --- Evaluation ---
func calculateAuc(normalScores, attackingScores: seq[float]): float =
  ## Probability that a random attacking game has a higher score than a random normal game.
  let normalScores = normalScores.sorted
  for score in attackingScores:
    result += (normalScores.lowerBound(score) + normalScores.upperBound(score)) / 2
  result /= normalScores.len.float * attackingScores.len.float

func groupedAuc[T](
    normalGames, attackingGames: seq[WonGame],
    model: Model,
    group: proc(game: WonGame): T {.noSideEffect.},
): float =
  ## AUC when only comparing games in the same group.
  func groupedScores(games: seq[WonGame]): Table[T, seq[float]] =
    for game in games:
      result.mgetOrPut(group(game), @[]).add(
        game.values.normalized(model).attackingScore(model)
      )

  let normalScores = normalGames.groupedScores
  var numCompared = 0
  for key, scores in attackingGames.groupedScores:
    # Smaller groups don't allow a meaningful comparison
    if normalScores.getOrDefault(key).len >= 20:
      result += calculateAuc(normalScores[key], scores) * scores.len.float
      numCompared += scores.len
  doAssert numCompared > 0, "No group has enough games"
  result /= numCompared.float

proc evaluate(onlineGames, otbGames, attackingGames: seq[WonGame], model: Model) =
  let
    sortedPlies = attackingGames.mapIt(it.numPlies).sorted
    # Ten groups with the same number of attacking games
    lengthLimits = (1 .. 9).toSeq.mapIt(sortedPlies[it * sortedPlies.len div 10])

  func everyGame(game: WonGame): int =
    0
  func samePlayer(game: WonGame): string =
    game.winner
  func similarLength(game: WonGame): int =
    lengthLimits.upperBound(game.numPlies)

  template auc(normalGames, group: untyped): float =
    groupedAuc(normalGames, attackingGames, model, group)

  echo fmt"Games: {attackingGames.len} attacking, {otbGames.len} over-the-board, {onlineGames.len} online"
  echo "Probability that an attacking game gets a higher score than ..."
  echo fmt"  an over-the-board game:                    {auc(otbGames, everyGame):.4f}"
  echo fmt"  an over-the-board game of the same player: {auc(otbGames, samePlayer):.4f}"
  echo fmt"  an over-the-board game of similar length:  {auc(otbGames, similarLength):.4f}"
  echo fmt"  an online game:                            {auc(onlineGames, everyGame):.4f}"

proc writeModel(model: Model) =
  var content = """
## Generated by tuneweights.nim, run `nimble calcParams` to update it.

import features

const attackingModel* = Model(
  params: [
"""
  for feature, param in model.params:
    content &=
      &"    {feature}: (mean: {param.mean:.6f}, std: {param.std:.6f}, weight: {param.weight:.6f}),\n"
  content &= &"  ],\n  bias: {model.bias:.6f},\n)\n"
  writeFile(modelPath, content)

proc main() =
  doAssert dirExists(otbGamesDir), "Run `nimble downloadData` first"

  echo "Loading games..."
  let
    attackingTable = loadAttackingGames()
    attackingGames = attackingTable.values.toSeq
    onlineGames = loadNormalGames(
      onlineGamesDir,
      attackingTable,
      proc(game: Game, index: int): bool =
        index mod onlineTestInterval == 0,
    )
    otbGames = loadNormalGames(
      otbGamesDir,
      attackingTable,
      proc(game: Game, index: int): bool =
        game.hasTestPlayer,
    )

  func select(games: seq[WonGame], isTest: bool): seq[WonGame] =
    games.filterIt(it.isTest == isTest)

  let trainModel = train(
    onlineGames.select(isTest = false) & otbGames.select(isTest = false),
    attackingGames.select(isTest = false),
  )
  for isTest in [false, true]:
    echo if isTest: "\n--- Test Games ---" else: "\n--- Training Games ---"
    evaluate(
      onlineGames.select(isTest),
      otbGames.select(isTest),
      attackingGames.select(isTest),
      trainModel,
    )

  # The final model uses all available games
  writeModel(train(onlineGames & otbGames, attackingGames))
  echo "\nUpdated ", modelPath

when isMainModule:
  main()
