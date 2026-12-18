# Changelog

## 1.17.1 – 2026-12-17

- Hovering a group member on the map shows their name in their class colour, and "(dead)" if they are dead. Hovering your own arrow shows your name, and hovering a ping shows who sent it, the kind of ping, where it is and how long ago. Several under the cursor at once are listed together.

## 1.17.0 – 2026-12-17

- Group pings: Alt-click the map to ping a spot for your party or raid. Hold Alt and drag to pick Attack, Warning, On my way or Assist instead. Group members who run Seamless Map see the ping on their map with your name, at the map's edge when it is out of view (click the edge marker to go there), and on their minimap. The ping also comes with a sound and a chat line. Pings last 15 seconds. Alt-right-click clears them from your map.
- In raids, only the leader's and assistants' pings are shown by default.
- New options: group pings, pings on the minimap, ping sound, pings in chat, and raid leaders only. `/smap pings` switches pings on or off.
- Leaving a city map (right-click or "< Back") now lands on the zone the city is in, zoomed in, instead of wherever the bigger map was left.

## 1.16.0 – 2026-12-10

- Options panel in the game's AddOns options (or `/smap config`): checkboxes for graveyards / spirit healers and for following your character, and buttons to open the map, open the original map and reset the window.

## 1.15.3 – 2026-12-10

- Added the three spirit healer locations in Riverglades.

## 1.15.2 – 2026-12-10

- Added the three spirit healer locations in Mount Hyjal.
- Removed the graveyard learning and the `/smap addgrave` / `delgrave` commands; locations are built in only.

## 1.15.1 – 2026-12-10

- Graveyard markers only show once you zoom in on a zone, not on the whole continent or world.

## 1.15.0 – 2026-12-10

- Graveyards and spirit healers are marked on the map. Positions come from the game's own graveyard list, plus Questie's spirit healer data when Questie is loaded. `/smap graves` hides or shows them.

## 1.14.7 – 2026-12-10

- Fixed quest rewards not showing in the quest details at all.

## 1.14.6 – 2026-12-09

- The cleaned sea near the coasts now eases into the open sea instead of ending at a visible change of tone.
- Removed more leftover scraps of old coastal hatching, and an islet on the Kalimdor map that was cut in half beside "The Great Sea".

## 1.14.5 – 2026-12-09

- Coasts have a single, generated hatching: the zone maps' own soft coastal water and hatching strips are cut away, so old and new hatching no longer sit side by side.
- The land north of Eastern Plaguelands now runs on to the top of the map instead of stopping at a flat seam.
- Sea under removed hatching takes the colour and grain of the open sea; fixed blocky patches near the map border and small dark dashes that repeated in the sea.

## 1.14.4 – 2026-12-09

- Coasts now have one style of hatching: a fine fringe at the same pitch as the zone maps' own coastal hatching, in place of the wide continent-scale lines.
- Zone art ends on a tight edge instead of fading out, which removes the dark smudge around zones such as Eastern Plaguelands and Riverglades.

## 1.14.3 – 2026-12-09

- Sea hatching on the continent maps is now drawn fresh around the actual coastline instead of being copied from the old painting, which removes the mirrored blocks, pale patches and lines that stopped along a straight edge.
- Filler land that is not covered by a zone map gets an uneven shoreline instead of ruler-straight cuts.

## 1.14.2 – 2026-12-09

- Quest details: rewards are now shown as item buttons with icon, quality colour, stack count and the item tooltip on hover (shift-click links the item, ctrl-click previews it). Item rewards were missing before.
- Money is shown with coin icons, and money and experience each get their own row.
- Quest text no longer runs off the right edge of the panel.
- The hatched lines in the sea on the continent maps are redrawn as crisp strokes, so they stay sharp when zoomed in on a zone.

## 1.14.1 – 2026-12-09

- The world view's background is now the game's own painted map (sea, hatching, sea creatures, far islands) instead of a smoothed fill; only the two painted continents are removed, and the gaps are refilled with the painting's own sea texture.
- Removed stray strips of border parchment that showed above and below each continent on the world view.

## 1.14.0 – 2026-12-09

- The quest log key now opens Seamless Map with its quest panel, and other addons' "open quest" actions open that quest there. The separate "Quest Log" button is gone.
- Right-click a quest in the panel for a menu: details, show on the map, track, share, abandon. Shift-click tracks or untracks.
- Dungeon maps moved to a bundled companion addon (Seamless Map - Dungeon Maps) that loads only when a dungeon map is first opened.
- The see-through overlay is switched off for now while it is reworked.
- The options panel is gone: pins from other map addons, gathering nodes, dungeon entrances and quest markers are simply always shown.
- Background artwork is half the previous resolution, making the addon much smaller.

## 1.13.0 – 2026-12-09

- Quest details now open inside Seamless Map: click a quest in the quest panel to read its description, objectives and rewards, and to track, share or abandon it.
- Clicking a quest icon on the map opens that quest in the quest panel (for quests in your log).

## 1.12.0 – 2026-12-09

- The player arrow is larger and sits on a gold ring so it stands out from quest icons.
- The ring pulses when the map opens or "Find me" is pressed, to show where you are.
- Opening the map and "Find me" now always use the same zoom: roughly your zone and its neighbours.

## 1.11.2 – 2026-12-06

- Holding Shift over a Questie icon now shows the extra tooltip detail, as on the default map.

## 1.11.1 – 2026-12-06

- Fixed the game's own quest log not opening (it was being replaced by Seamless Map), so sharing, abandoning and tracking quests work again.
- Added a "Quest Log" button to the quest panel that opens the game's quest log.
- Quests in the quest panel are indented under their zone headers.

## 1.11.0

- Restored the original painted sea around both continents, cleaned up only near the coast.
- Fixed zone names that were hidden or cut off where neighbouring zones overlap (for example Camp Taurajo and Razorfen Downs in the Barrens).
- More uniform filler for empty land between zones.

## Earlier versions

- One draggable, zoomable map per continent with every zone stitched in, and a single world map holding both continents.
- City maps: the map opens on the city you are standing in, and "Find me" does the same.
- Quest panel beside the map, grouped by zone, with click-to-locate.
- See-through overlay mode with line art (`/smap overlay`, `/smap lines`, `/smap tint`, `/smap alpha`).
- Dungeon entrance markers and dungeon maps.
- Questie and other HereBeDragons pins shown on the map.
- The map key opens Seamless Map; `/smap blizz` opens the original map.
