import std/[strformat, unittest]
import nimchess
import core, model

proc testGame(moves: string, gameResult = "1-0", headers = ""): Game =
  let games = readPgnFromString(
    &"""[Event "Test"]
[White "W"]
[Black "B"]
[Result "{gameResult}"]
{headers}
{moves} {gameResult}
"""
  )
  doAssert games.len == 1
  games[0]

proc values(moves: string, player: Color): FeatureValues =
  moves.testGame.featureValues(player)

suite "Features":
  test "king pressure":
    # Bc4 attacks f7, then Qh5 attacks f7 as well
    let features = values("1. e4 a6 2. Bc4 a5 3. Qh5", white)
    check features[kingZoneAttackers] == (0 + 1 + 2) / 3
    # e4, c4 and h5 are four, four and three king steps away from e8
    check features[distanceToKing] == (4 + 4 + 3) / 3
    # All squares around the king are occupied by black pieces
    check features[kingEscapeSquares] == 0.0

  test "king escape squares are empty and not attacked":
    # e7 is empty after 1... e5
    check values("1. e4 e5 2. a3", white)[kingEscapeSquares] == (0 + 1) / 2
    # The knight on g6 attacks e7
    check values("1. e4 e5 2. Nf3 a6 3. Nxe5 a5 4. Ng6", white)[kingEscapeSquares] ==
      (0 + 1 + 1 + 0) / 4

  test "the same moves have the same values for both colors":
    let
      whiteValues = values("1. e4 a6 2. Bc4 a5 3. Qh5 h6", white)
      blackValues = values("1. a3 e5 2. a4 Bc5 3. h3 Qh4", black)
    for feature in [kingZoneAttackers, distanceToKing, pawnStorms, rookQueenThreats]:
      check whiteValues[feature] == blackValues[feature]

  test "piece offers":
    # Gives up a bishop for a pawn next to the king
    let bishop = values("1. e4 e5 2. Bc4 a6 3. Bxf7+ Kxf7 4. a3", white)
    check bishop[pieceOffers] == 1.0
    check bishop[pieceOffersNearKing] == 1.0
    check bishop[bigHangingPieces] == 0.0

    let queen = values("1. e4 e5 2. Qh5 Nc6 3. Qxe5+ Be7 4. Qe6", white)
    check queen[pieceOffers] == 2.0
    check queen[bigHangingPieces] == 2.0

  test "pieces that hang after moving another piece":
    # The queen on h5 is attacked by the pawn on g6
    let features = values("1. e4 e5 2. Qh5 g6 3. a3", white)
    check features[pieceOffers] == 0.0
    check features[bigHangingPieces] == 1.0

  test "captures and trades that don't lose material aren't piece offers":
    # e5 isn't defended
    check values("1. e4 e5 2. Nf3 Nf6 3. Nxe5", white)[pieceOffers] == 0.0
    # The knight on d4 is attacked by a knight, but defended by the queen
    check values("1. e4 e5 2. Nf3 Nc6 3. d4 exd4 4. Nxd4", white)[pieceOffers] == 0.0

  test "lasting material deficits":
    # The balance before each move is 0, 0, 0, -2, -2 with pawns and 0, 0, 0, -3, -3 without
    let features = values("1. e4 e5 2. Bc4 a6 3. Bxf7+ Kxf7 4. a3 a5 5. a4", white)
    check features[movesDown] == 1 / 5
    check features[movesDownInOfficers] == 1 / 5
    check features[worstMaterialBalance] == -2.0
    check features[finalMaterialBalance] == -2.0

  test "unfinished exchanges aren't lasting material deficits":
    let features = values("1. e4 d5 2. exd5 Qxd5 3. a3 a6", black)
    check features[worstMaterialBalance] == 0.0
    check features[movesDown] == 0.0

  test "final position":
    let features =
      values("1. e4 d5 2. exd5 Qxd5 3. Nc3 Qe5+ 4. Qe2 Qxe2+ 5. Bxe2", white)
    check features[piecesAtEnd] == 28.0
    check features[officersAtEnd] == 12.0
    check features[queensAtEnd] == 0.0
    check features[earlyQueenExchange] == 1.0

suite "Scores":
  test "blunders in lost games don't count as sacrifices":
    const
      sacrifice = "1. e4 e5 2. Bc4 a6 3. Bxf7+ Kxf7 4. a3 a5 5. a4"
      noSacrifice = "1. e4 e5 2. Bc4 a6 3. a3 a5 4. a4"
    proc score(moves, gameResult: string): float =
      moves.testGame(gameResult).attackingScore(white, attackingModel)

    check score(sacrifice, "1-0") > score(noSacrifice, "1-0")
    check score(sacrifice, "1-0") > score(sacrifice, "0-1")

suite "Games":
  test "results":
    for (gameResult, white, black) in [
      ("1-0", Win, Loss),
      ("0-1", Loss, Win),
      ("1/2-1/2", Draw, Draw),
      ("*", Unfinished, Unfinished),
    ]:
      let game = testGame("1. e4 e5", gameResult)
      check game.resultFor(Color.white) == white
      check game.resultFor(Color.black) == black

  test "minimum rating":
    let game =
      testGame("1. e4 e5", headers = "[WhiteElo \"2400\"]\n[BlackElo \"2300\"]\n")
    check game.hasMinRating(2300)
    check not game.hasMinRating(2301)
    check testGame("1. e4 e5").hasMinRating(0)
    check not testGame("1. e4 e5").hasMinRating(1)

  test "games in which a player didn't move are excluded":
    check testGame("1. e4 e5").shouldIncludeGame
    check not testGame("1. e4").shouldIncludeGame
