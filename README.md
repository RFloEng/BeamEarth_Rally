# Earth Rally

![Earth Rally](mod/levels/beamng_earth/scenarios/earth_rally.jpg)

An add-on for [BeamNG.Earth](https://github.com/TecnaGamer/BeamNG.Earth): give it the KML of a rally, or draw one on the
map, and drive it on the real world's roads in BeamNG.drive.

- Special stages with a start clock, checkpoints, a flying finish and a stop control.
- Pacenotes made from the road and read by the game's own co-driver.
- Road sections between the stages, with traffic, GPS, a road book, a time allowed and penalties at the time controls.
- Closed park and service, and the side roads of a stage closed.
- A rally creator: a full-screen map to draw stages and road sections, or to change an imported KML.
- Each rally is also in the game's Scenarios menu, and your progress is kept.

## You need

- BeamNG.drive (tested with 0.41).
- [BeamNG.Earth](https://github.com/TecnaGamer/BeamNG.Earth) 1.11.6 or newer, installed and with its app running.

## Install

1. Download [`dist/earth_rally.zip`](dist/earth_rally.zip) (open it and press "Download raw file").
2. Put it, still zipped, in the `mods` folder of the game's user folder, usually
   `%LOCALAPPDATA%\BeamNG\BeamNG.drive\current\mods`.
3. Start the game. Earth Rally changes no file of BeamNG.Earth.

## Drive

1. Load BeamNG.Earth and press Ctrl+Alt+Y (or radial menu > Sandbox > Earth Rally).
2. Add a rally. Either press "Open the KML folder", copy your KML there and press "Look again"; or press "Rally creator" and
   draw it.
3. Choose the rally and press "Go to the start". You can also start it from the game's menu, in Scenarios.

No rallies come with the mod. Use KML files of your own or ones that you may use.

## A rally

1. **Closed Park** (parc fermé). The rally starts there. It is where the KML says; without that, in a town near the first stage, on
   open ground beside a road.
2. **Road section**, with traffic and the GPS. The traffic is kept off the next stage's road. The road book shows
   the next junctions as tulip drawings, with the distance from the start and from the one before.
   The time allowed is the route planner's driving time x 1.15 (the window has a slider) + 1 minute, rounded up to whole minutes.
3. **Time control**, about 120 m before the start. Its zone, the last 25 m, is painted on the road: yellow is wait, green is go
   in, red is late. 10 s for every minute late, and every minute early.
   Too early: stop at the red boards and wait for your minute; driving on past them clocks you in.
4. **Start.** Stop with the nose at the line: the clock on the start tree counts down. A false start costs 10 s.
5. **Stage**, with no GPS and no traffic: the co-driver reads the notes. The roads that join it are closed. Checkpoints
   on the way give split times; one missed costs 30 s.
6. **Flying finish**: the time stops while you drive through it.
7. **Stop control**, about 250 m on: stop there. The next road section's clock starts.

It ends back in the Closed Park (or at the finish the KML names). When the stages start to repeat there is a service.

The co-driver's voice, language and timing are those of the game: Options > Gameplay > Rally. The notes are measured
from the map's road, so they know nothing of crests, bumps or surface.

## The rally creator

The window's button "Rally creator" opens a map over the whole screen (BeamNG.Earth's own: its app must be running).

- "+ New stage", then click where it starts, along the road, and where it finishes. The line follows the roads. Points can be
  dragged, added (click on the line) and removed (right-click).
- For each stage: name, times driven, order, direction. Closed Park, Service and Finish are optional.
- The itinerary shows the road sections with their distance and the time allowed.
- The road sections (dashed blue) can be made to pass where you want: click one on the map or in the itinerary, then drag its
  line or press "Add points to pass by". Up to ten points each. One that runs along a stage's road is marked in pink and named
  below the itinerary. The game's GPS and road book follow the points.
- Any KML of the folder can be opened and changed. One that the creator did not make is never written over: the changed rally
  is saved as a new file.
- "Save" writes a KML in the folder `earthRally`: it can be given to others, or opened in Google Earth. Saving a rally again
  clears its progress and its best times.

## The KML

One line per stage, named with its number: `SS 1 - Name`, or `SS 1+3 - Name` when driven twice (`Stage 1` works too).
A line with few points is laid on the road by the route planner. All of the rest is optional:

| In the KML | Meaning |
| --- | --- |
| a point `Closed Park` | the closed park (parc fermé) |
| a point `Start`, `Finish` | start and finish of the rally |
| a point `Service` | the service park |
| a line `Road section 1` or `Liaison 1` | the way a road section takes |
| in the folder of one stage: `Start`, `Finish`, `Time control`, `Stop`, `CP1`... | its start, finish, time control, stop control, checkpoints |

The usual Spanish names (`Salida`, `Llegada`, `Enlace`...) are understood too; the game's window shows them in English.

## State

A work in progress. Not yet tested in the game: a whole rally driven from beginning to end, the service, and the return to the
closed park.

## Build and test

`python build.py` makes `dist/earth_rally.zip` from `mod/`; `python build.py --install` also copies it, unpacked, to this
computer's game (do not keep the zip in `mods` too).

`python tests/test_logic.py`, `tests/test_notes.py`, `tests/test_roadbook.py` (pure parts) and `tests/test_game.py` (a whole
rally in a simulated game) need `pip install lupa`. Set `RALLY_KMLS` to a folder of KML files to check those too.
`node tests/test_creator.mjs` tests the creator's sums; `tests/creator.html` is its page with a stand-in for the game, for a
browser.

## License

MIT, the same as BeamNG.Earth: see [LICENSE](LICENSE). BeamNG.drive is a trademark of BeamNG GmbH. This is an unofficial fan
project, not made by BeamNG GmbH or by the author of BeamNG.Earth.
