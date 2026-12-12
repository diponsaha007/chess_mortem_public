# Chess Mortem

Chess Mortem reviews your chess games and explains every move in plain English.
It's a free chess analyzer that runs on your phone.

Add your online username and the app finds your recent games. You can also share
a game from your chess app, or paste a PGN.

[![Play the Chess Mortem video on YouTube](.github/video.jpg)](https://www.youtube.com/watch?v=zEQpWeblFD8)

▶ [Watch the video on YouTube](https://www.youtube.com/watch?v=zEQpWeblFD8)

## What you get

- **Game review**: every move is rated, from Brilliant to Blunder, with one line
  on what happened: the fork you allowed, the piece you left hanging, the win
  you missed.
- **Better moves**: on every mistake, miss or blunder, see the move you should
  have played and why, then watch the line on the board.
- **Key moves**: jump straight to the moves that decided the game.
- **Puzzles from your games**: solve the positions where you or your opponent
  went wrong.
- **100,000 rated puzzles**: pick a theme, such as forks, pins, mates or
  endgames. The puzzles follow your rating as it changes.
- **Board from a picture**: share/open any picture of a chessboard, and 
  analyze on from there. You can also set up any position by hand or analyze on a free board.
- **What if**: try any move in any position and see whether it would have
  worked.
- **Accuracy**: scores for both players, overall and in the opening, middlegame
  and endgame, with a graph of who was winning when.
- **Stockfish**: version 16 is included, and 18 is an optional download. Set the
  depth from 10 to 22.
- **Openings**: see the name of the opening and where the game left the book.
- **Sharing**: send a game as a GIF, or as a PGN with every move's rating and
  evaluation.
- **AI explanations (optional)**: ask for more on any move, using a free key
  from Groq, Google Gemini, OpenRouter or NVIDIA NIM. No card needed.
- **Boards and pieces**: choose from several themes and piece sets.

The app is open source (GPL), with no ads, sign-up or daily limit. Analysis and
puzzles work offline, and your games stay on your phone. Two things are sent,
and only if you use these features: your username, to the site you play on, to
find your games; and the position, the moves around it and the engine's
assessment, to your AI provider, when you ask for an explanation.

## Building

```bash
flutter pub get
flutter run --release
```

A release build has no Logs screen. To include it,

```bash
flutter run --release --dart-define=SHOW_LOGS=true
```

Debug builds (`flutter run`) always have it.

## Privacy

The app collects nothing. See [PRIVACY.md](PRIVACY.md).

## License

Copyright © 2026 Apurba Saha

Chess Mortem is free software under the GNU General Public License, version 3
or later (see [LICENSE](LICENSE)). It is built on the
[Stockfish](https://github.com/official-stockfish/Stockfish) engine, also GPL-3.0.
