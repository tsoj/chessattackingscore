import std/[algorithm, math, sequtils]
import nimchess
import features, utils

export features, utils

const
  pieceValues = [pawn: 1, knight: 3, bishop: 3, rook: 5, queen: 9, king: 100]
  winningAdvantage = 3
  minOfferedValue = 2
  minBigHangingValue = 4

  # These are counted for each move of the player and then divided by the number of moves
  perMoveFeatures = {
    checks, forcingMoves, pawnStorms, rookQueenThreats, coordinatedAttacks,
    kingZoneAttackers, kingEscapeSquares, distanceToKing,
  }

func materialBalance(position: Position, us: Color, pieces: Slice[Piece]): int =
  for piece in pieces:
    result +=
      pieceValues[piece] *
      (position[us, piece].countSetBits - position[us.opposite, piece].countSetBits)

func staticExchange(position: Position, target: Square, attacker: Color): int =
  ## Material that `attacker` wins by starting a capture sequence on `target`, if both
  ## sides always capture with their least valuable piece. Ignores pins and x-ray attacks.
  let targetPiece = position.pieceAt(target)
  if targetPiece in [noPiece, king] or empty(position.attackers(attacker, target)):
    return 0

  var attackerValues: array[Color, seq[int]]
  for color in [white, black]:
    for square in position.attackers(color, target):
      attackerValues[color].add pieceValues[position.pieceAt(square)]
    attackerValues[color].sort

  var
    gains = @[pieceValues[targetPiece]]
    valueOnTarget = attackerValues[attacker][0]
    numUsed: array[Color, int]
    side = attacker.opposite
  numUsed[attacker] = 1

  while numUsed[side] < attackerValues[side].len:
    let
      value = attackerValues[side][numUsed[side]]
      isDefended = numUsed[side.opposite] < attackerValues[side.opposite].len
    if value == pieceValues[king] and isDefended:
      break
    gains.add(valueOnTarget - gains[^1])
    valueOnTarget = value
    inc numUsed[side]
    side = side.opposite

  # Both sides can stop capturing when it isn't worth it
  for i in countdown(gains.high - 1, 0):
    gains[i] = min(gains[i], -gains[i + 1])
  max(0, gains[0])

func capturedValue(position: Position, move: Move): int =
  if move.isEnPassantCapture:
    pieceValues[pawn]
  elif move.isCapture:
    pieceValues[position.pieceAt(move.target)]
  else:
    0

func addAttackingMoves(
    values: var FeatureValues, position, newPosition: Position, move: Move
) =
  let
    us = position.us
    enemyKing = position.kingSquare(us.opposite)
    kingZone = mask3x3(enemyKing)
    movedPiece = position.pieceAt(move.source)
    isCheck = newPosition.inCheck(us.opposite)

  values[checks] += isCheck.float
  values[forcingMoves] += isCheck.float + move.isCapture.float

  if movedPiece in [rook, queen] and
      not empty(rook.attackMask(move.target, 0.Bitboard) and kingZone):
    values[rookQueenThreats] += 1

  # Pawns move freely in the endgame, so that doesn't count as a pawn storm
  if movedPiece == pawn and position.occupancy.countSetBits >= 18:
    let
      targetRank = move.target.rankNumber
      kingRank = enemyKing.rankNumber
      isInFrontOfKing =
        if us == white:
          targetRank < kingRank
        else:
          targetRank > kingRank
    if isInFrontOfKing and abs(move.target.fileNumber - enemyKing.fileNumber) <= 2:
      values[pawnStorms] += 1

  var attackers = 0.Bitboard
  for square in kingZone:
    attackers |= position.attackers(us, square)
  if attackers.countSetBits >= 3:
    values[coordinatedAttacks] += 1

func addKingPressure(
    values: var FeatureValues, newPosition: Position, us: Color, move: Move
) =
  let
    enemyKing = newPosition.kingSquare(us.opposite)
    kingZone = mask3x3(enemyKing)

  for piece in pawn .. queen:
    for square in newPosition[us, piece]:
      if not empty(newPosition.attacksFrom(piece, square) and kingZone):
        values[kingZoneAttackers] += 1

  for square in kingZone and not newPosition[us.opposite]:
    if empty newPosition.attackers(us, square):
      values[kingEscapeSquares] += 1

  values[distanceToKing] += squareDistance(move.target, enemyKing).float

func addPieceOffers(
    values: var FeatureValues, position, newPosition: Position, move: Move
) =
  let
    us = position.us
    capturedValue = position.capturedValue(move)

  func lossOn(square: Square): int =
    newPosition.staticExchange(square, attacker = us.opposite) - capturedValue

  if not move.isCastling and move.target.lossOn >= minOfferedValue:
    values[pieceOffers] += 1
    if squareDistance(move.target, position.kingSquare(us.opposite)) <= 2:
      values[pieceOffersNearKing] += 1

  # Other pieces aren't valuable enough
  for square in newPosition[us] and (newPosition[rook] or newPosition[queen]):
    if square.lossOn >= minBigHangingValue:
      values[bigHangingPieces] += 1
      break

func featureValues*(game: Game, player: Color): FeatureValues =
  ## Expects that the player made at least one move.
  var
    position = game.startPosition
    # Before each move of the player, i.e. after the opponent could recapture
    balances, officerBalances: seq[int]

  for ply, move in game.moves:
    let newPosition = position.doMove(move)

    if ply < 30 and empty(newPosition[queen]):
      result[earlyQueenExchange] = 1

    if position.us == player:
      balances.add position.materialBalance(player, pawn .. queen)
      officerBalances.add position.materialBalance(player, knight .. queen)
      result.addKingPressure(newPosition, player, move)
      result.addPieceOffers(position, newPosition, move)
      # Otherwise this would also count converting a winning material advantage
      if balances[^1] < winningAdvantage:
        result.addAttackingMoves(position, newPosition, move)

    position = newPosition

  let numMoves = balances.len
  doAssert numMoves > 0, "The player didn't make any moves"

  func lasting(balances: seq[int]): seq[int] =
    ## Ignores unfinished exchanges by using the better balance of two moves in a row.
    zip(balances, balances[1 ..^ 1]).mapIt(max(it[0], it[1]))

  let
    lastingBalances = balances.lasting
    lastingOfficerBalances = officerBalances.lasting
  result[movesDown] = lastingBalances.countIt(it <= -1) / numMoves
  result[movesDownInOfficers] = lastingOfficerBalances.countIt(it <= -2) / numMoves
  result[worstMaterialBalance] = min(lastingBalances & 0).float

  result[finalMaterialBalance] = position.materialBalance(player, pawn .. queen).float
  result[piecesAtEnd] = position.occupancy.countSetBits.float
  result[officersAtEnd] =
    countSetBits(position.occupancy and not (position[pawn] or position[king])).float
  result[queensAtEnd] = position[queen].countSetBits.float

  for feature in perMoveFeatures:
    result[feature] /= numMoves.float

func normalized*(values: FeatureValues, model: Model): FeatureValues =
  for feature, param in model.params:
    result[feature] = (values[feature] - param.mean) / param.std

func attackingScore*(normalizedValues: FeatureValues, model: Model): float =
  ## Between 0 and 1. The average won game has a score of 0.5.
  var sum = model.bias
  for feature, param in model.params:
    sum += param.weight * normalizedValues[feature]
  1.0 / (1.0 + exp(-sum))

func attackingScore*(game: Game, player: Color, model: Model): float =
  var values = game.featureValues(player).normalized(model)
  if game.resultFor(player) notin {Win, Draw}:
    for feature in sacrificeFeatures:
      values[feature] = 0.0 # the average of won games
  values.attackingScore(model)
