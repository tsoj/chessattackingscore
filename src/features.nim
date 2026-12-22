type
  AttackingFeature* = enum
    advancedPieces
    bishopQueenThreats
    capturesNearKing
    centralPawnBreaks
    checks
    coordinatedAttacks
    f7F2Attacks
    forcingMoves
    forfeitedCastlingGames
    knightOutposts
    movesNearKing
    oppositeSideCastlingGames
    pawnStorms
    rookInvasions
    rookQueenThreats
    sacrificeScorePerWinMove
    shortGameBonusPerWin
    shieldDestruction
    kingLinePressure
    rookOpenFileAttacks
    earlyQueenExchange

  FeatureWeights* = object
    weights*: array[AttackingFeature, float]
    bias*: float
