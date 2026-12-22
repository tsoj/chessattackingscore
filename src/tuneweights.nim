import std/[os, strutils, math, random, strformat, times, options, sets, algorithm]
import nimchess
import features, utils, core

type GameData = tuple[rawScores: array[AttackingFeature, float], targetLabel: float]

const
  attackingTarget = 1.0
  normalTarget = 0.5

proc preprocessGamesFromFolder(
    folderPath: string, targetLabel: float, maxGamesPerClass: int
): seq[GameData] =
  echo "\nProcessing games from '",
    folderPath, "' with target score ", targetLabel, "..."

  var
    processedData: seq[GameData] = @[]
    seenGames: HashSet[string]
    numDuplicates = 0

  if not dirExists(folderPath):
    echo "Warning: Directory ", folderPath, " does not exist"
    return processedData

  var pgnFiles: seq[string] = @[]
  for file in walkDir(folderPath):
    if file.kind == pcFile and file.path.endsWith(".pgn"):
      pgnFiles.add(file.path)

  if pgnFiles.len == 0:
    echo "Warning: No .pgn files found in ", folderPath
    return processedData

  # let isAttackingSet = (targetLabel == 1.0)

  for pgnPath in pgnFiles:
    if processedData.len >= maxGamesPerClass:
      echo "\nReached max_games_per_class limit of ", maxGamesPerClass, " for this set."
      break

    echo "path: ", pgnPath
    for game in readPgnFileIter(pgnPath):
      if processedData.len >= maxGamesPerClass:
        break

      let winnerOpt = getWinner(game)

      if game.shouldIncludeGame and winnerOpt.isSome:
        let winnerPlayerName = winnerOpt.get()
        if winnerPlayerName != "?":
          # The same game often appears in multiple collections
          if seenGames.containsOrIncl(game.startPosition.fen & $game.moves):
            inc numDuplicates
            continue

          let stats = analyseGame(game, winnerPlayerName)
          let rawScores = getRawFeatureScores(stats)
          processedData.add((rawScores, targetLabel))

  # Shuffle the data
  shuffle(processedData)

  echo "Found ", processedData.len, " valid player-perspectives in ", folderPath, "."
  echo "Skipped ", numDuplicates, " duplicate games."
  return processedData

proc calculateLoss(trainingData: seq[GameData], weights: FeatureWeights): float =
  var totalError = 0.0

  for data in trainingData:
    let predictedScore = getAttackingScore(data.rawScores, weights)
    totalError += (predictedScore - data.targetLabel) ^ 2

  return totalError / trainingData.len.float

proc calculateGradient(
    weights: FeatureWeights, trainingData: seq[GameData]
): FeatureWeights =
  if trainingData.len == 0:
    return
  let invCount = 1.0 / trainingData.len.float

  for data in trainingData:
    let normalizedScores = getNormalizedFeatureScores(data.rawScores)
    var linearScore = 0.0
    for feature in AttackingFeature:
      linearScore += weights.weights[feature] * normalizedScores[feature]

    let predicted = 1.0 / (1.0 + exp(-linearScore))
    let error = predicted - data.targetLabel
    let dLossDz = 2.0 * error * predicted * (1.0 - predicted)

    for feature in AttackingFeature:
      result.weights[feature] += dLossDz * normalizedScores[feature]

  for feature in AttackingFeature:
    result.weights[feature] *= invCount

proc calibrateBiasForNormalMean(
    weights: var FeatureWeights,
    normalData: seq[GameData],
    targetMean: float = normalTarget,
) =
  ## Adjusts only `weights[bias]` so mean prediction on `normalData` equals `targetMean`.
  doAssert normalData.len > 0

  # Calculate current mean prediction
  var currentMean = 0.0
  for data in normalData:
    currentMean += getAttackingScore(data.rawScores, weights)
  currentMean /= normalData.len.float

  # Simple iterative adjustment
  let error = targetMean - currentMean
  weights.bias += error * 2.0 # Scale factor to speed up convergence

proc updateWeights(
    currentWeights: var FeatureWeights, gradient: FeatureWeights, lr: float
) =
  for feature in AttackingFeature:
    currentWeights.weights[feature] -= lr * gradient.weights[feature]

proc calculateAuc(normalScores, attackingScores: seq[float]): float =
  ## Probability that a random attacking game is scored higher than a random normal game.
  let sortedNormal = normalScores.sorted
  for score in attackingScores:
    let
      numLower = sortedNormal.lowerBound(score)
      numLowerOrEqual = sortedNormal.upperBound(score)
    result += (numLower + numLowerOrEqual).float / 2.0
  result /= normalScores.len.float * attackingScores.len.float

proc evaluatePerformance(
    normalDataset: seq[GameData],
    attackingDataset: seq[GameData],
    weights: FeatureWeights,
    datasetName: string,
) =
  doAssert normalDataset.len > 0 and attackingDataset.len > 0

  var normalScores: seq[float] = @[]
  var attackingScores: seq[float] = @[]

  for data in normalDataset:
    let score = getAttackingScore(data.rawScores, weights)
    normalScores.add(score)

  for data in attackingDataset:
    let score = getAttackingScore(data.rawScores, weights)
    attackingScores.add(score)

  echo "\n--- ", datasetName, " Performance ---"

  let
    avgNormal = normalScores.sum / normalScores.len.float
    avgAttacking = attackingScores.sum / attackingScores.len.float
    auc = calculateAuc(normalScores, attackingScores)
  echo fmt"Average score for 'normal' games:    {avgNormal:.4f} (Target: {normalTarget})"
  echo fmt"Average score for 'attacking' games: {avgAttacking:.4f} (Target: {attackingTarget})"
  echo fmt"AUC (0.5 is random, 1.0 is perfect): {auc:.4f}"

proc createTrainTestSplit(
    data: seq[GameData], testSplit: float
): (seq[GameData], seq[GameData]) =
  var data = data
  data.shuffle

  let splitIdx = int(data.len.float * (1.0 - testSplit))
  let trainData = data[0 ..< splitIdx]
  let testData = data[splitIdx ..^ 1]
  return (trainData, testData)

proc writeFeatureWeightsFile(weights: FeatureWeights) =
  ##[
  Write the feature weights directly to the source file.
  ]##
  let filePath = "src/weights.nim"

  var content =
    fmt"""##[
Feature weights for chess attacking score calculation.
These weights determine the relative importance of each attacking feature.

This file is automatically updated by the tuneweights.nim script on {now().utc}.
]##

import features

const featureWeights* = FeatureWeights(
  weights: [
"""

  for feature in AttackingFeature:
    content.add(fmt"    {feature}: {weights.weights[feature]:.6f}," & "\n")

  content.add(
    fmt"""
  ],
  bias: {weights.bias:.6f},
)
"""
  )

  try:
    writeFile(filePath, content)
    echo fmt"Successfully updated {filePath}"
  except Exception as e:
    echo fmt"Error writing to {filePath}: {e.msg}"

proc trainWeights(
    normalTrain, attackingTrain: seq[GameData], maxIterations: int, learningRate: float
): FeatureWeights =
  ## Full-batch gradient descent, starting with all weights at zero.
  const logInterval = 500

  doAssert attackingTrain.len > 0, "No attacking training data."
  doAssert normalTrain.len > 0, "No normal training data. Bias cannot be recalibrated."

  echo "\nTraining on ",
    normalTrain.len, " normal and ", attackingTrain.len, " attacking games with ",
    maxIterations, " iterations..."

  var runningLoss = 0.0
  for iteration in 1 .. maxIterations:
    var currentTrain = normalTrain
    currentTrain.shuffle
    currentTrain.setLen min(currentTrain.len, attackingTrain.len)
    currentTrain.add attackingTrain

    let gradient = calculateGradient(result, currentTrain)
    updateWeights(result, gradient, learningRate)
    # Keeps the mean prediction for normal games at `normalTarget`
    calibrateBiasForNormalMean(result, normalTrain)

    runningLoss += calculateLoss(currentTrain, result)

    if iteration mod logInterval == 0:
      echo "Iteration ",
        iteration, ", Loss: ", formatFloat(runningLoss / logInterval.float, ffDecimal, 6)
      runningLoss = 0.0

proc main() =
  const
    normalGamesDir = "./data/non_attacking_games"
    attackingGamesDir = "./data/attacking_games"
    maxGamesPerClass = 500000
    maxIterations = 5000
    testSplit = 0.2
    learningRate = 0.1

  randomize(8767128)

  # Pre-process all data
  let
    normalData =
      preprocessGamesFromFolder(normalGamesDir, normalTarget, maxGamesPerClass)
    attackingData =
      preprocessGamesFromFolder(attackingGamesDir, attackingTarget, maxGamesPerClass)

  # Measure how well the features generalize to games not used for training
  echo "\n--- Evaluating with ", int(testSplit * 100), "% held-out games ---"
  let
    (normalTrain, normalTest) = createTrainTestSplit(normalData, testSplit)
    (attackingTrain, attackingTest) = createTrainTestSplit(attackingData, testSplit)
    splitWeights =
      trainWeights(normalTrain, attackingTrain, maxIterations, learningRate)
  evaluatePerformance(normalTrain, attackingTrain, splitWeights, "Training Set")
  evaluatePerformance(normalTest, attackingTest, splitWeights, "Test Set")

  # The final weights use all available data
  echo "\n--- Training final weights on all games ---"
  let finalWeights =
    trainWeights(normalData, attackingData, maxIterations, learningRate)
  writeFeatureWeightsFile(finalWeights)
  evaluatePerformance(normalData, attackingData, finalWeights, "All Games")

when isMainModule:
  main()
