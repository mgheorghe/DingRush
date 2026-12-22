# DingRush for WoW Forever

DingRush is a leveling addon for WoW Forever. It plans your character's way to level 60 in the least play time, for
any race and class, shows you what to do now and next, and adjusts the plan when you do something else. It never plays
for you.

**This is a beta.** Some things are still rough. It records your play on your own computer to help improve the plans (see
[What it records](#what-it-records)).

## Install

### With WowUp

1. In WowUp, choose your **World of Warcraft: Forever** install.
2. Open **Get Addons** and click **Install from URL**.
3. Paste `https://github.com/mgheorghe/DingRush`, click **Import**, then **Install**.

WowUp installs all the DingRush folders at once and updates them when a new version is out.

### By hand

1. Close the game.
2. Download the zip from the newest release on the
   [Releases page](https://github.com/mgheorghe/DingRush/releases).
3. Copy **every folder inside the zip** (they all start with `DingRush`) into
   `World of Warcraft\_forever_\Interface\AddOns`.
4. Start the game. At the character screen, open **AddOns** and check that DingRush is on.

To update, delete the old `DingRush*` folders from `Interface\AddOns` and copy in the new ones.

Most folders are plans and data that load only for the race and class you play, so keeping them all costs nothing.
Other addons are optional. DingRush brings its own quest data, so it can plan the way again from where you stand
without Questie; with Questie installed it uses its own facts first and Questie's for anything missing. TomTom,
GatherMate2 and TradeSkillMaster are used when they are there, and DingRush has its own arrow, gathering spots and
auction prices (`/dr ahscan`) when they are not.

After an update that adds folders, restart the game: `/reload` does not find new folders.

## First steps in the game

- Log in. The DingRush window sits on the right of the screen. Drag it to move it. `/dr lock` stops the dragging.
- **NOW** is what to do, with where to go and how far. **NEXT** is the step after it. The top line says when the plan
  gets you to 60, and whether you are ahead of it or behind.
- Quests on the plan are accepted and turned in for you. Hold **Shift** while you talk to an NPC to do it yourself,
  or turn this off with `/dr auto`.
- `/dr` lists every command, and `/dr help <command>` explains one.
- `/dr window` shows or hides the window.
- `/dr plan` opens the plan: the zones you level in and when you reach 60.
- `/dr settings` opens the settings.
- `/dr gear` shows gear upgrades. `/dr dungeon` lists the dungeons for your level.

## What it records

The beta keeps a record of your play: quests, kills, loot, deaths, travel, money, skills, gear, and what you do next
to the plan's steps. It also checks the game world against DingRush's copy: NPCs, quest areas, flight paths and
vendors. Everything stays in DingRush's SavedVariables file on your computer. The addon cannot send it anywhere: a
WoW addon has no internet access. The only thing it tells other players' copies of DingRush is its own version
number, so they can say when a newer one is out (the hidden channel for it can be turned off on the Data settings page).

Nothing it records names your account, and what you choose to share never holds your character's name or realm, your
other characters' names, chat, or other players' names. The world checks can be turned off in `/dr settings`, under
the Survey options.

### Sharing your play (optional)

Your play data helps tune the plans for everyone. To share it:

- Install the **DingRush Uploader** for Windows from https://dingrush.artistrywonder.com/download. It's a small
  tray app that sends what is new after you log out. In the app, press **Connect** and sign in.
- Or drop your `DingRush.lua` SavedVariables file on the site's
  [Load addon data](https://dingrush.artistrywonder.com/load) page.

The tester page, https://dingrush.artistrywonder.com/beta, explains it step by step, including how to delete what
you shared. Notes you type with `/dr mark` are sent exactly as you typed them, so keep them free of anything private.

## Report a problem

- **A step looks wrong?** Click the small red **wrong?** on the NOW card. It notes the step and what you do next.
- **A bug?** Type `/dr report`, copy the text from the box, and paste it into a new issue at
  https://github.com/mgheorghe/DingRush/issues. The report holds no names, and nothing is sent by itself.

A good report says what you expected and what happened, your race, class and level, where you were, and whether it
happens every time. Add a screenshot if it helps.

## Licences

The code is MIT ([LICENSE](LICENSE); the bundled LibDeflate keeps its zlib licence). The plans DingRush computes are
CC0 ([LICENSE-DATA](LICENSE-DATA)). The `DingRush_Data*`, `DingRush_Gear_*` and `DingRush_Nodes` folders hold cMaNGOS
classic-db data under GPL-3.0, with their own `LICENSE`, `COPYRIGHT.md` and `CREDITS.md`.

World of Warcraft content belongs to Blizzard. DingRush is a fan-made addon, not affiliated with Blizzard or WoW
Forever.
