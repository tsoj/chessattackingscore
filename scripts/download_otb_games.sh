#!/usr/bin/env bash
# Downloads over-the-board games of well-known players from PGN Mentor (https://www.pgnmentor.com).
# They are used as "normal" games for tuning the feature weights.
set -euo pipefail

target_dir="$(dirname "$0")/../data/otb_games"

players=(
  # Used for training
  Adams Alekhine Anand Anderssen Andersson Aronian Botvinnik Bronstein Capablanca Carlsen
  Chigorin Christiansen Fischer Flohr Geller Giri Karpov Kasparov Keres Korchnoi Kramnik
  Larsen Leko Marshall Morphy Najdorf Nimzowitsch Petrosian PolgarJ Polugaevsky Portisch
  Rapport Reshevsky Rubinstein Shirov Smyslov Spassky Spielmann Stein Szabo Tal Topalov
  # Used for testing, see `testPlayers` in src/tuneweights.nim
  Blackburne Caruana Euwe Gelfand Ivanchuk Kamsky Karjakin Lasker Mamedyarov Morozevich
  Nakamura Short Steinitz Tarrasch
)

mkdir -p "$target_dir"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

for player in "${players[@]}"; do
  if [[ -f "$target_dir/$player.pgn" ]]; then
    continue
  fi
  echo "Downloading $player"
  curl -fsS --retry 2 -m 60 "https://www.pgnmentor.com/players/$player.zip" -o "$tmp_dir/$player.zip"
  unzip -qo -j "$tmp_dir/$player.zip" "$player.pgn" -d "$tmp_dir"
  mv "$tmp_dir/$player.pgn" "$target_dir/$player.pgn"
done
echo "Done"
