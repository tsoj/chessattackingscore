import std/[unittest, strformat]
import nimchess
import core, utils

func testGame(moves: string, gameResult = "1-0", headers = ""): string =
  &"""[Event "Test"]
[White "W"]
[Black "B"]
[Result "{gameResult}"]
{headers}
{moves} {gameResult}
"""

proc scores(moves, player: string, gameResult = "1-0"): array[AttackingFeature, float] =
  let games = readPgnFromString(testGame(moves, gameResult))
  doAssert games.len == 1
  getRawFeatureScores(analyseGame(games[0], player))

suite "Features":
  test "king line pressure is credited to the attacking player":
    # White queen on the e-file, facing the black king on e8, after 3 of 4 moves
    const moves = "1. e4 e5 2. Qe2 a6 3. a3 a5 4. a4"
    check scores(moves, "W")[kingLinePressure] == 3 / 4
    check scores(moves, "B")[kingLinePressure] == 0.0

  test "king line pressure works for black":
    const moves = "1. e4 e5 2. a3 Qe7 3. a4 a6"
    check scores(moves, "W", "0-1")[kingLinePressure] == 0.0
    check scores(moves, "B", "0-1")[kingLinePressure] == 2 / 3

  test "f7/f2 attacks count when a piece attacks the square from its new position":
    const whiteAttacks = "1. e4 e5 2. Bc4 a6 3. a3"
    check scores(whiteAttacks, "W")[f7F2Attacks] == 1 / 3
    check scores(whiteAttacks, "B")[f7F2Attacks] == 0.0

    const blackAttacks = "1. e4 e5 2. a3 Bc5 3. a4 a6"
    check scores(blackAttacks, "W")[f7F2Attacks] == 0.0
    check scores(blackAttacks, "B")[f7F2Attacks] == 1 / 3

  test "f7/f2 attacks count captures on the square":
    # Bc4 attacks f7, Bxf7+ captures on it
    check scores("1. e4 e5 2. Bc4 a6 3. Bxf7+", "W")[f7F2Attacks] == 2 / 3

  test "opposite side castling counts for both players in either order":
    const
      whiteFirst = "1. e4 d5 2. Nf3 Nc6 3. Be2 Bg4 4. O-O Qd6 5. a3 O-O-O"
      blackFirst = "1. e4 d5 2. Nf3 Nc6 3. Be2 Bg4 4. a3 Qd6 5. a4 O-O-O 6. O-O"
    for moves in [whiteFirst, blackFirst]:
      for player in ["W", "B"]:
        check scores(moves, player)[oppositeSideCastlingGames] == 1.0

  test "same side castling is not opposite side castling":
    const moves = "1. e4 e5 2. Nf3 Nf6 3. Be2 Be7 4. O-O O-O"
    for player in ["W", "B"]:
      check scores(moves, player)[oppositeSideCastlingGames] == 0.0

  test "rook invasions count rooks moving to the opponent's home ranks":
    # The rook starts on the fourth rank, so it was already advanced
    check scores("1. a4 b5 2. axb5 a5 3. b6 a4 4. Rxa4 Bb7 5. Rxa8", "W")[
      rookInvasions
    ] == 0.0
    # 5. Rxa7 goes from the first to the seventh rank
    check scores("1. a4 b5 2. axb5 a6 3. bxa6 Nc6 4. a7 Rxa7 5. Rxa7", "W")[
      rookInvasions
    ] == 1 / 5
    # A rook that only moves to the third rank doesn't count
    check scores("1. a4 a5 2. Ra3 b6 3. Rh3 b5", "W")[rookInvasions] == 0.0

suite "Games":
  test "result for player":
    for (gameResult, white, black) in [
      ("1-0", Win, Loss),
      ("0-1", Loss, Win),
      ("1/2-1/2", Draw, Draw),
      ("*", Unfinished, Unfinished),
    ]:
      let game = readPgnFromString(testGame("1. e4 e5", gameResult))[0]
      check resultForPlayer(game, "W") == white
      check resultForPlayer(game, "B") == black

  test "minimum rating applies to the lower rated player":
    const elos = "[WhiteElo \"2400\"]\n[BlackElo \"2300\"]\n"
    let game = readPgnFromString(testGame("1. e4 e5", headers = elos))[0]
    check game.hasMinRating(0)
    check game.hasMinRating(2300)
    check not game.hasMinRating(2301)

  test "minimum rating rejects games without ratings":
    let game = readPgnFromString(testGame("1. e4 e5"))[0]
    check game.hasMinRating(0)
    check not game.hasMinRating(1)
