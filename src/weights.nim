##[
Feature weights for chess attacking score calculation.
These weights determine the relative importance of each attacking feature.

This file is automatically updated by the tuneweights.nim script on 2026-12-22T00:06:49Z.
]##

import features

const featureWeights* = FeatureWeights(
  weights: [
    advancedPieces: 0.306973,
    bishopQueenThreats: -0.001724,
    capturesNearKing: 0.083332,
    centralPawnBreaks: 0.044755,
    checks: 0.134851,
    coordinatedAttacks: 0.087412,
    f7F2Attacks: 0.008215,
    forcingMoves: -0.194541,
    forfeitedCastlingGames: 0.017137,
    knightOutposts: -0.015788,
    movesNearKing: 0.030890,
    oppositeSideCastlingGames: 0.024779,
    pawnStorms: 0.090376,
    rookInvasions: -0.033245,
    rookQueenThreats: 0.118806,
    sacrificeScorePerWinMove: 0.315513,
    shortGameBonusPerWin: 0.332389,
    shieldDestruction: 0.121621,
    kingLinePressure: 0.105144,
    rookOpenFileAttacks: 0.007779,
    earlyQueenExchange: -0.235625,
  ],
  bias: -0.315082,
)
