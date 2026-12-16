# Global Board

A global leaderboard for Roblox that doesn't fill your console with "request was added to queue". One ModuleScript.

![global-board demo](images/demo.svg)

Real counts from the module in Studio, using its test option for a fake data store.

- **Few requests.** Scores wait in memory and are sent now and then, only if they changed. The list is read once per server, not once per player.
- **Weekly, daily and monthly boards** that empty themselves.
- **Huge numbers.** Ordered data stores stop at about 9 quintillion. With `big = true` there's no limit, which simulators need.
- **Nothing lost.** A failed write is tried again, and a score is sent when the player leaves.

## Use it

Copy `src/GlobalBoard.luau` into a ModuleScript in ServerScriptService, then from a server Script:

```lua
local GlobalBoard = require(game.ServerScriptService.GlobalBoard)
local board = GlobalBoard.new("Coins", { size = 10 })

board:onUpdate(function(rows)
	for _, row in rows do
		print(row.rank, row.name, row.value)
	end
end)
board:run()

-- Whenever the score changes, as often as you like:
board:set(player.UserId, coins)
```

In Studio, turn on **Game Settings > Security > Enable Studio Access to API Services**. Test accounts made by Studio have negative ids, which can't be stored, so they don't show up.

## Settings

| Setting | Default | Meaning |
| --- | --- | --- |
| `size` | 50 | How many rows, up to 100 |
| `readEvery`, `writeEvery` | 60, 60 | Seconds between reads, and between writes |
| `period` | `"ever"` | Or `"day"`, `"week"`, `"month"`. All in UTC, weeks start on Monday |
| `keepBest` | `true` | Keeps the best score. Use `false` for things that can go down, such as coins in hand |
| `lowestWins` | `false` | For fastest times. Only whole numbers are stored, so use milliseconds |
| `big` | `false` | For numbers above 9 quintillion. Keeps about 6 digits |

Don't change `big` on a board that has scores already, because they are stored differently.

## Limits

- A new score can take up to about two minutes to show everywhere.
- It's for showing scores, not for saving them. Keep the real value in the player's own data.
- On a weekly board you decide what to send: the points from this week, not the total.
- Two boards make twice the requests. Raise `readEvery` if you have many.
- The tests use a pretend data store that follows the same rules. Try it once in your own published game too.
## Tests

`python scripts/make_test_place.py` builds `dist/TestPlace.rbxlx`. Open it in Studio, press Play and read the Output window.
Bug reports are welcome, see [CONTRIBUTING.md](CONTRIBUTING.md). Built with help from AI coding tools. Not made by or connected to Roblox. [MIT licence](LICENSE).