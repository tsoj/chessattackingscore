type
  AttackingFeature* = enum
    # Attacking moves
    checks
    forcingMoves
    pawnStorms
    rookQueenThreats
    # King pressure
    coordinatedAttacks
    kingZoneAttackers
    kingEscapeSquares
    distanceToKing
    # Sacrifices
    pieceOffers
    pieceOffersNearKing
    bigHangingPieces
    movesDown
    movesDownInOfficers
    worstMaterialBalance
    # End of the game
    finalMaterialBalance
    earlyQueenExchange
    piecesAtEnd
    officersAtEnd
    queensAtEnd

  FeatureValues* = array[AttackingFeature, float]

  Model* = object
    params*: array[AttackingFeature, tuple[mean, std, weight: float]]
    bias*: float

const sacrificeFeatures* = {pieceOffers .. finalMaterialBalance}
  ## In lost games these measure blunders instead of sacrifices.
