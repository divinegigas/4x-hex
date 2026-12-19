# Dark Fantasy Hex 4X — Game Design Outline

> Snapshot of the living design doc (Claude Docs). The live doc is the source of truth; refresh this copy when it changes.
>
> 2026-12-11: this copy adds Arlo's decisions from Dec 10 and 11: seasons last three monthly rounds, with a small chance of an early or late winter; cities are founded by Settlers; Engineers build farms, mines and districts; building and training take rounds; no farms on water; PC first, Android port after.
>
> 2026-12-11 (evening): adds Arlo's city borders and city screen: cities control land 2 tiles out, borders grow with population at high morale or can be bought with gold, and the city screen has Production, Population, Agriculture and Economics tabs. The live doc does not have any of these Dec 10-11 changes yet.
>
> 2026-12-12 (evening): adds Arlo's armies: every army has a general whose level caps its size, lieutenants split off into smaller armies, units wait in city reserves or garrison supply camps, accepted placeholder numbers for units, and the step 5 plan (section 15). The border morale line drops from 120 to 110. These army changes are also in the live doc; the earlier Dec 10-12 changes are still only in this copy.
>
> 2026-12-12: adds Arlo's next batch: citizens (one worked tile per person, a Citizens tab), a city production stat that sets how fast units and improvements are made, engineers clearing forests, lumber camps, market and manufacturing districts, a map about 5 times bigger and blue borders. The live doc does not have these yet either.

2026-11-21 · Arlo

## 1. Overview

A turn-based, dark fantasy 4X strategy game for PC, with an Android port to follow, played on a hex map where every round is a month and seasons last three months. The depth lives in management: food, logistics, stamina and morale decide wars more than unit variety does.

**Platform and engine:** PC first (Linux, developed natively on Fedora), then an Android port, built in Godot. Decided Dec 10: get the PC experience right, then port.

**Design pillars**

1. **Logistics wins wars.** Armies live and die by supply lines that can be seen, drawn, raided and starved.
2. **Seasons drive planning.** Food, movement, morale and XP all swing with the season; winter is a decision, not a pause.
3. **Stack the multipliers.** Morale, unit type, tier and commanders multiply together. Mastery is rewarded with huge swings, and the math is always shown.
4. **A living, hostile world.** City states, mercenaries and savages act on their own, and rebellion feeds those factions.
5. **Simple units, deep management.** Few unit types; complexity comes from economy, supply and command.

**Scope for version 1:** Humans only. All other races are designed as data so they slot in later (see section 5).

## 2. Turns, rounds and seasons

Every faction takes one turn per round. Each round is one month, and each season (spring, summer, fall, winter) lasts three months, so a year is 12 rounds. (Arlo, Dec 11: replaces one round per season.)

**Uneven winters:** each year there is a small chance (placeholder 2%) that winter starts a month early, taking the last month of fall, and a separate small chance (placeholder 2%) that it stays a month longer, taking the first month of spring. Both can happen in the same year, for a five-month winter. Players hear about it only when it happens.

**Turn order:** set each round by the faction leader's Leader stat, highest first.

**Round flow**

1. When the month starts a new season, the season flips: every tile swaps to its seasonal art and stats.
2. Each faction takes its turn in Leader-stat order (players, city states, mercenaries, savages).
3. End of round: food production and consumption resolve, stamina and morale update, supply connectivity is checked, starvation applies.

**Seasonal effects**

| Effect | Spring | Summer | Fall | Winter |
|---|---|---|---|---|
| Farm output | ×0.5 | ×1 (baseline) | ×2 | Almost none |
| Movement cost | Normal | ×0.5 | Normal | ×2 |
| Morale drift | Gain | — | — | Loss |
| XP gain | Normal | Normal | Normal | ×2 |
| Commander pool | Grows | — | — | — |

Per-round effects such as morale drift now apply every month, so their placeholder sizes need retuning.

**Season-only content:** some resources or events can only be found in a specific season.

Winter is deliberately harsh (slow, hungry, demoralising) but doubles XP. That turns a winter campaign into a real gamble instead of a dead season. Possible extra winter upside: frozen rivers and lakes become passable (open question).

## 3. Map

The world is a hex tile map. Each tile has four seasonal states, each with its own art and stats.

- **Tile data:** terrain type, owner, improvement (district, farm, mine, camp, road), resource yields, movement cost, and a stat block per season.
- **Seasonal art:** four versions of every terrain type. First art pass (Dec 12): the free KayKit Medieval Hexagon Pack (CC0), baked to sprites under dark moonlit lighting, with a colour cast per season and snow and ice in winter. Later: Blender recolours per race, the paid KayKit version (units, season textures), generated portraits and icons.
- **Savage spawn tiles:** caves, swamps and similar terrain where savages appear. How many there are is set in game setup.
- **Ravaged tiles:** pillaged or ravaged land loses yield for a period (length to be decided).
- **Season-only features:** resources or sites that only appear in one season.

**Map size (Dec 12):** about 5 times the earlier area (placeholder 90 × 62 tiles). Rivers scale with the map. Tripled on Dec 12 (156 × 107), then 1.5 times that area on Dec 14 (191 × 131).

**Continents map (Arlo, Dec 14):** 3 to 5 large land masses in one big ocean with some islands; lakes on the big land; sand-dune deserts on the west coasts, the way weather patterns would leave them. Rivers open into the sea and lakes through sandy estuaries. Swamps sit level with the land around them. Desert (placeholder): slow to cross, no food, a little gold, no snow in winter.

**Calendar (Arlo, Dec 14):** month 1 is the first month of spring, counting through to 12.

**Clearing land (Arlo, Dec 11):** Engineers can clear a forest. It becomes plains and gives a one-time load of wood (placeholders: 3 rounds, 5 gold, +20 wood). Clearing uses the Engineers' own labour, so it takes the same rounds whatever the city's production.

**Game setup options (so far):** number of savage spawn tiles. Likely more: map size, number of players and city states, victory conditions enabled.

## 4. Factions in play

Four categories of faction share the map. Only players found new cities (with Settlers, section 6); the other three exist to trade with, hire, fight or fear.

| Category | Who controls it | Role | Behaviour |
|---|---|---|---|
| Players | Human or AI | Full civilisations | Found cities, research, build armies, pursue victory |
| City states | AI (mini) | Neutral towns that grow into cities | Expand and grow like players but never found new cities; there to trade with or conquer |
| Mercenary bands | AI | Bounty hunters and raiders | Set up war camps; attack players and city states for bounties or resources |
| Savages | AI | Hostile monsters | Barbarians, werewolves, goblins, ogres; cannot be reasoned with; spawn from lair tiles |

### Rebellion lifecycle

Units, towns or parts of a population can rebel when morale falls below 50.

1. **Rebels become savages** for a set number of turns (x).
2. **They then become a mercenary band**, available for bounties and hire.

Rebellion feeds the neutral factions instead of being a plain penalty.

### AI build note

City-state AI is player AI minus founding cities and diplomacy. Build it first as a stepping stone to the full rival AI.

### Built in step 11 (Dec 17, placeholder numbers in data/city_states.json)

- Six city states are placed at the start, at least 12 tiles from your capital, 14 from each other and 7 from lairs. They take turns being a trade town (gold focus), war town (materials) or farm town (food), and start with 4 people, a small garrison and a warden (a level 3 general).
- Each turn a city state keeps a garrison of 2 + 1 per 4 people (up to 6 units), keeps one engineer building its kind's farms, mines, markets and so on next to the city, and never trains settlers.
- Its warden leads the reserve out against savages, free mercenaries or a side it hates within 4 tiles, chases up to 6 tiles from the city, then comes home.
- Attitude toward you runs from -100 to 100 and drifts 1 a turn back to 0. Attacking it: -40. Taking or plundering any city state: -25 with the others. Tearing up a road near it: -10. Clearing a lair near it: +15. Beating savages or mercenaries near it: +10. Gifts: 0.4 per gold (Gift 25 or Gift 100).
- Standings: Hostile under -50, Wary, Neutral from -10, Friendly from 30, Allied from 70. A hostile city state attacks your armies and pieces near it and puts half its gold (up to 100) on your head as a bounty, at most once every 12 turns.
- Trade pact: at Friendly with one of your cities within 14 tiles. You get 3 gold and 2 food a turn (to your nearest city), it gets 2 gold, and its attitude rises 1 a turn. It ends under 10 attitude or if you attack it.
- City states don't wake savage lairs; bands that are already awake still raid them.
- Not yet: city states trading or fighting each other, spending their savings, their own town models.

### Built in step 12 (Dec 17, placeholder numbers in data/rivals.json)

Rival AI only (tech, victory, art and audio come later).

- Three rival kingdoms start in each game: Elves, Orcs and Dwarves, all on the Human rules until step 15 gives each race its own. Each is placed about 24 tiles from your capital (at least 18), 20 from each other and 6 from lairs, and starts like you: a capital of 5 people, a settler, an engineer and a general.
- A rival plays the same game you do, with the same economy, units, generals, armies, supply and battles. Each turn it hires a general once war is near (up to 3, keeping 30 gold spare), and each city trains one thing: units when an enemy army is near, a garrison of 1 + 1 per 4 people (up to 4), a settler (up to 6 cities, from 6 people, to the best site within 9 tiles), an engineer per city (farm, lumber camp, mine, farm, market, manufacturing within 3 tiles), then a field army of 4 units per general (up to 12) where a general waits.
- Peace for the first 24 turns, then war on you, the other rivals and the city states. Attacking a rival starts its war at once. From 8 turns before the war it hires generals and trains the field army.
- Armies of at least 3 units (leaving 1 home) march on the enemy city with the best score within 16 tiles of their cities: nearer is better, each defending unit counts as 2 tiles, a city state as 4 more. Before each attack the AI plays the fight out 24 times and attacks when it wins at least 60%, or 40% near its own cities. Lone pieces are always fair game.
- An army goes home to refill when it falls under 3 units, half health or 60 morale, unless it can still take the city it marches on. Before the war, and when no city is in reach, armies clear awake lairs within 7 tiles of their cities. A waiting general leads the reserve out against enemy armies within 5 tiles of a city.
- Take one of a rival's cities and it puts 30% of its gold (at least 30, at most 80) on your head. A rival with no cities and no settler has fallen.
- UI: news when a rival's war starts, it founds a city within 16 tiles of yours, attacks or takes your pieces and cities, posts a bounty or falls; rival cards show "at peace until turn N" or "at war"; the Military tab lists the rivals. Debug: "+ Rival" puts one a few tiles away with 4 units and 3 turns of peace; "Watch rivals" steps the view through their armies.
- Known gap: on the usual 20 to 30 tile march, savage bands often wear rival armies down, so in AI-only test games they rarely take a city. Close by they do.
- Not yet: diplomacy, rivals building camps and roads, hiring mercenaries, posting bounties other than for a lost city, tech and race rules.

## 5. Races

Version 1 ships with Humans only. Every race is defined as data (stat modifiers, unit list, starting setup, resource rules), so adding one means adding a config file, not new code.

| Race | Status | Play style |
|---|---|---|
| Humans | Version 1 (baseline) | The standard ruleset everything else is measured against |
| Elves | Planned | Close to baseline, slight advantages and disadvantages (to be designed) |
| Orcs | Planned | Close to baseline, slight advantages and disadvantages (to be designed) |
| Dwarves | Planned | Close to baseline, slight advantages and disadvantages (to be designed) |
| Grey Aliens | Planned | Asymmetric; breaks the core loop on purpose |

### Race template

Fill one of these per race:

- **Starting setup:** starting city or other start, starting units
- **Stat modifiers:** economy, combat, morale, stamina, movement
- **Unit roster changes:** renamed, replaced or unique units per tier
- **Resource rules:** which resources they use and need
- **Seasonal quirks:** any changes to seasonal effects
- **Unique mechanic:** one thing that makes them play differently

### Humans (baseline)

Use every rule in this document as written. No modifiers.

### Elves

*To be designed using the template.*

### Orcs

*To be designed using the template.*

### Dwarves

*To be designed using the template.*

### Grey Aliens

Very weak start, strongest late game. Their aim is to stay unnoticed until they gain momentum.

- **Starting setup:** a crashed mothership (instead of a city), 1 builder, 2 squads of tier 5 ranged units.
- **Tech:** start at tier 1 technologies while they repair the mothership.
- **Units:** cannot replace their starting units. Cannot build units below tier 3; until tier 3 is unlocked and the infrastructure built, they can only build scouts and engineers.
- **Resources:** no food. They use building materials, gold and biomass. Biomass is gathered from any battlefield and from winning any fight, so they cannot expand without carnage.
- **Morale:** none. No morale bonuses or penalties, which also means no 4× stacking.
- **Early game:** preying on savage lairs gives biomass without alerting other players.

| Tier | Unit theme |
|---|---|
| 3 | Constructed horrors (Frankenstein-style stitched monsters) |
| 4 | Mutant monsters |
| 5 | "Perfect clones": true Grey Aliens with ray guns and plasma swords |

Their tier progression doubles as a reveal: other players see corpse-horrors first and only meet actual Greys late in the game.

## 6. Cities and districts

**Settlers found cities.** Every new city is founded by Settlers, a civilian unit. A city trains Settlers for food and gold over a few rounds, and the people who leave with them come out of its population when training starts. Settlers travel to an unclaimed site (grassland or plains, not a lair, at least a few tiles from any other city) and settle there; the new city starts with the settlers' people and a little food. Each player starts with a capital, one Settlers unit and one Engineers unit.

A city starts on one tile and grows outward: every district, farm, mine and military camp must sit on a tile adjoining the city or its existing development.

**Engineers build, and building takes rounds.** Farms, mines and districts are built by Engineers standing on the tile, not by the city. The cost is paid when work starts, and the Engineers can't move while they work. Stopping loses the work and its cost.

**Production sets the speed (Arlo, Dec 11).** Every city has a production stat. Each unit and improvement needs an amount of work (placeholders: settlers 12, engineers 8, farm and lumber camp 8, mine 12, districts 16), and each round the city puts its production into it until it is done.
- **Production** = (2 base + 0.5 per person + manufacturing districts) × pace × morale, at least 1 (placeholders). A new city of 5 people makes 4.5 a round.
- **Engineers use the owning city's production.** An improvement gets the full production of the city it will belong to every round, so a strong city's engineers build faster. Several jobs for one city don't split the rate (simple for now; a split is an easy change later).

**Training takes rounds too.** A city trains one unit at a time (placeholder), and the unit appears at the city, or the nearest free tile, when training is done.

*Earlier idea, replaced Dec 10:* each city could train a unit, upgrade a tile and construct a district in the same turn, with resources as the only limit.

**Tile types (so far)**

| Tile | Purpose |
|---|---|
| City centre | Starting tile; upgradable |
| District | Specialised buildings (e.g. entertainment) |
| Farm | Food; output swings with the seasons. Not on water, rivers included |
| Mine | Stone and other materials |
| Lumber camp | Wood, on forest only |
| Market district | Gold for the city (placeholder +4 gold) |
| Manufacturing district | Raises the city's production (placeholder +4) |
| Military camp | Unit production and support |

**Example district: Entertainment.** Increases stamina and morale recovery at the cost of gold and food production.

**Engineers:** civilian engineers build civilian infrastructure: farms, mines and districts (decided Dec 10). Cities can't build them on their own.

Districts (entertainment, market, manufacturing) need no citizens: they give their yields to the city directly. Farms, mines and lumber camps only yield while a citizen works them.

*Full district list: to be designed.*

### Control range and borders (Arlo, Dec 11)

- **Control range:** a new city claims every unowned tile up to 2 tiles out from its centre (19 tiles). Settlers can't found a city on claimed land.
- **Worked tiles (Arlo, Dec 11):** a city works one claimed tile per whole person, plus its centre for free. The rest of the border is controlled land that yields nothing until a citizen works it. This replaced the Dec 11 placeholder (inner ring plus developed tiles), so a bigger border gives more choice, not more output.
- **Border growth (one tile at a time since Dec 14):** while the city's morale is high (placeholder: 110 or more out of 200, lowered from 120 on Dec 12), every new person (placeholder, was 2 people a ring) adds one tile to the border: the free tile next to it nearest the centre, then the one the city's focus likes best. People grown at lower morale, and people lost, don't move it.
- **Buying land:** a city can buy its next tile with gold (placeholder: 15 gold, plus 3 for every tile already added). Buying doesn't need high morale.
- **Limits:** growth never takes tiles that another city or faction already owns. The border stops at 5 tiles (placeholder).

### City screen (Arlo, Dec 11)

Selecting your city opens a screen with tabs, so it isn't one overwhelming panel:

| Tab | Shows |
|---|---|
| Production | The production stat and what it's made of; what's being made now (training, and Engineers' builds for this city), with what can be made listed under it; work pace |
| Citizens | How many citizens there are, which tiles they work and what each gives; the city's focus; move a citizen by clicking a tile or a button |
| Population | Population, stamina, morale and why it moves, manpower, rebellion risk; the border, growth toward the next tile and buying land |
| Agriculture | Food stored, grown, eaten and spoiled, farms and the season's farm output; rations |
| Economics | Gold, wood and stone per round, and the city's districts with what each gives; to be built out later (taxes, trade) |

### Citizens (Arlo, Dec 11)

- A city can't work more tiles than it has citizens (one per whole person).
- **Focus:** balanced, food, wood and stone, or gold. New citizens go to the best free tile for the focus, and picking a focus moves everybody to the best tiles for it.
- **Moving citizens:** on the Citizens tab, click a tile of the city's land on the map (or its button) to put a citizen there; with nobody free, the citizen on the weakest tile moves. Click a worked tile to take its citizen off; an idle citizen goes back to work at the end of the round.
- When the city shrinks, the citizens on its weakest tiles go home first.

## 7. Resources and economy

Five resources, with food as the one that drives everything else.

| Resource | Main use |
|---|---|
| Manpower | Labour and recruits; scaled by stamina and pace |
| Food | Feeds population and armies; stored up to a cap |
| Wood | Building material |
| Stone | Building material |
| Gold | Upkeep, districts, bounties, ransoms |

Grey Aliens replace food with **biomass** (section 5).

### Food balance

Each turn, a city's food stock changes by production minus consumption.

```latex
\text{Food}_{next} = \min\left(\text{Cap},\ \text{Food}_{now} + \text{Production} - \text{Consumption}\right)
```

- **Production** depends on farms and the season (spring ×0.5, fall ×2, winter almost none).
- **Consumption** depends on population, armies fed from the city, and ration level.
- **Storage cap** limits stockpiling; raising it is a likely tech and district goal.

### When a city's food hits zero

- Stamina can no longer recover from food.
- Morale drops.
- Population shrinks, which lowers manpower and food demand. Rate still to set (suggested starting point: 10% per turn).

## 8. Health, stamina and morale

Cities and armies both have three stats: health, stamina and morale. Stamina scales output; morale multiplies it.

### Stamina

- **Effect:** manpower is multiplied by stamina. At 80% stamina, all manpower is ×0.8 for the turn.
- **Recovery:** set by the previous turn's activity (pace and rations), plus districts, technology and actions.

### Morale (0–200)

```latex
\text{Morale multiplier} = \frac{\text{Morale}}{100}
```

- 200 = ×2 to damage, productivity, or whatever that unit or city does. 100 = ×1. 50 = ×0.5.
- **Below 50:** risk of the unit, town or part of the population rebelling (suggested: 1% chance per turn for every point below 50).
- Whether 0 morale means 0 output, or there is a floor, is still open.

### Pace and rations

Two separate controls per city or army. Normal pace and normal rations change nothing.

| Setting | Output | Food use | Stamina | Morale |
|---|---|---|---|---|
| Low pace | Lower | — | Gain | — |
| Normal pace | ×1 | — | 0 | — |
| High pace | Higher | — | Loss | — |
| Half rations | — | ×0.5 | Loss | Loss |
| Normal rations | — | ×1 | 0 | 0 |
| Extra rations | — | ×2 | Faster recovery | Gain |

Example combo: high pace plus extra rations gives more output with stamina held steady, at double food cost. Exact numbers are still to tune (suggested starting values: pace ×0.75 / ×1 / ×1.25 output, stamina +10 / 0 / −10).

### What moves morale

| Raises morale | Lowers morale |
|---|---|
| Winning battles | Casualties |
| Extra rations | Half rations and starvation |
| Spring | Winter |
| Ravaging a captured city (huge bonus) | Moving more than x tiles in a turn |
| Executing a captured commander | Staying stationary outside a city for more than x turns |
| Entertainment districts, techs, commander skills | Supply lines being cut |

### Stamina costs

- Movement costs x stamina per tile.
- High pace and half rations drain stamina.

## 9. Logistics and supply lines

Armies can only operate fully inside a supply radius, and food reaches them through a physical network of roads and camps that can be raided.

### How the network works

1. **City radius:** a city can extend supply lines up to its radius (example: 10 tiles) in any direction.
2. **Supply camps:** built by engineers inside the radius. Each camp has its own radius (example: 8 tiles), so an army can push 8 tiles further and build the next camp.
3. **Lines:** roads connecting cities and camps are built in a logistics overlay menu, so there is a visible line from producers to consumers.
4. **Operating zone:** an army operates fully on any tile inside any connected camp's or city's radius.
5. **Tech** increases radii and the maximum number of camps in a chain away from a city.

### Delivery (version 1)

Food is delivered instantly anywhere on a connected network each turn. Each turn the game checks which camps and armies are still connected to a producing city. Capacity limits and transit time can be added later.

### Splitting lines

Lines can split as much as you like, but every branch draws from the same limited production. Feeding several armies from one line means one daring raid can collapse them all.

### Camps

- Cost resources to build, and more to fortify.
- Built and repaired by engineers or combat engineers (section 10).
- Store food. A cut-off camp keeps feeding its armies until the stock runs out: about 1–2 turns by default, more with investment.
- Suggested: storage is a fixed amount, so a camp feeding three armies runs dry three times faster than one feeding a single army.

### Breaking lines

- **Pillage a line:** move an army onto a road tile and pillage it.
- **Raid a camp:** attack it and steal its stored resources. Baseline loss is 20% of stored food, reduced by tech and investment.
- Repairing pillaged roads: done by engineers or combat engineers.

### Starving armies

- Morale drops.
- Troops die.
- Stamina cannot recover.
- Armies can pillage the land for food to soften this, with trade-offs (suggested: tile ravaged for 2–4 seasons, grievance from the owner and nearby city states).

### Visuals

Roads shown as auto-connecting road tiles, with carts moving along them. Routes are drawn by tapping hex to hex (better on touchscreens than dragging).

### Built in step 6 (Dec 13, placeholder numbers in data/supply.json)

- Cities supply 8 tiles around them, camps 6. A camp is on the network when a road of yours runs to it from a city or another connected camp inside that one's radius; chains go up to 3 camps out.
- Engineers and combat engineers lay roads: one tile where they stand (2 wood + 1 gold, 1 turn) or a road order to a tile, laid tile by tile. Roads halve the moving cost. Cities and camps count as road.
- Camps must be built inside your supply zone. A connected camp is topped up to 12 food each turn from its city; a cut-off camp feeds its garrison and armies nearby from that store until it runs dry.
- Each unit in an army or garrison eats 1 food a turn from the nearest source. Out of supply: -15 morale and -20% health a turn, the dead leave, and an army that starves to nothing breaks up (its general goes home). Fed again: +5 morale and +10% health a turn.
- On screen: the supply zone (green, amber where only a cut-off store reaches), dashed supply lines along the roads and a red cross on cut-off camps, shown while an army or engineer is selected or with the Supply button (L). Roads are drawn as dirt tracks.
- Later: carts on the roads, stamina, tech-raised radii.

## 10. Units and combat

Six unit types at five tiers each, plus Settlers (civilian, no tiers). Battles are auto-resolved: armies are made of units, Total War style, but the player does not control the fight.

### Roster (Humans)

| Type | Role | Combat |
|---|---|---|
| Settlers | Found new cities; carry people out of an existing city | None |
| Engineer | Builds civilian infrastructure; builds and repairs supply camps and lines | None |
| Combat engineer | Builds military infrastructure; builds and repairs supply camps and lines | Some |
| Infantry | Line troops | Beats cavalry |
| Cavalry | Mobile strike | Beats ranged |
| Ranged | Archers | Beats infantry |
| Siege | Breaks fortifications | Strong against walls and camps, weak against units |

Tiers 1–5 for every combat type. Suggested for siege: strong against cities, camps and fortifications, weak against all units, so it always needs an escort.

### Armies (Arlo, Dec 12)

Every army is led by a general (section 11). Units outside an army wait in a city's reserve or at a supply camp. All numbers here are placeholders to tune.

- **One army per tile.** An army holds up to 6 units, capped by its general's level, and moves at its slowest unit's speed.
- **Unit cost:** food, gold and manpower, paid when training starts.
- **Base stats:** a tier 1 unit has 100 health and 10 damage. Each tier above adds 50%, so tier 2 is 150 / 15 and tier 3 is 225 / 22.5.
- **Siege:** strong against walls and camps, weak against units, so it needs an escort.
- **Art for now:** army units use the free KayKit Adventurers hero figures as placeholders (knight, rogue and mage are already baked). Paid unit packs can replace them later.

### Where trained units go (Arlo, Dec 12)

A unit trained in a city has three uses:

1. **Reserve:** it stays in the city and defends it.
2. **Reinforcement:** it leaves to join a general's army, if the army has room under its general's cap.
3. **Garrison:** it moves to a supply camp and is stationed there.

### Damage formula

```latex
\text{Damage} = \text{Base}_{tier} \times \text{Type} \times \frac{\text{Morale}}{100} \times \text{Stamina} \times \text{Commander} \times \text{Season} \times \text{RNG}
```

- **Type:** ×2 against the type it counters, otherwise ×1.
- **Tier:** higher tiers have higher base stats, so a tier 3 infantry still beats a tier 1 archer in a normal fight.
- **RNG:** ±15% on the final result.
- **Stacking is rewarded on purpose.** A tier 1 ranged unit at 200 morale gets ×4 against infantry and can smash low-morale tier 3 infantry.

### Battle preview

Before any attack, show the full math and the damage range (e.g. "expected 340–460"). Hidden values show as "?": some commanders have skills that hide their army's morale or stamina.

### Built in step 7 (Dec 13, placeholder numbers in data/battle.json)

- Battles are fought in 8 exchanges of simultaneous hits. Each unit strikes the type it counters first, otherwise the weakest enemy. A side breaks when its health drops under 40% of where it started.
- Hits follow the damage formula above with luck of ±15%. For now: armies' stamina counts as full, generals as ×1 (step 8 adds their bonuses), attackers in winter hit ×0.8, cities defend at ×1.25 (no walls yet), a camp's garrison gets up to +25% from its walls as long as they stand.
- Siege units batter camp walls while they stand and are weak against units.
- Right-clicking an enemy army, city or camp shows the preview first: chance to win, damage dealt and taken (10th to 90th percentile of 200 trial fights), expected losses and the hit math for each kind of unit. Attacking ends the army's move.
- Winners gain 10 morale, losers lose 15, and each unit lost costs 5 more. A beaten army falls back one tile, or is lost if it has nowhere to go; its general escapes home for now (ransom, execute and interrogate come with step 8, as do unit XP and battle XP).
- Taking a city brings its land with it; its reserve is lost, its morale drops 30 and its generals flee. Beating a camp clears its garrison, takes 20% of its food and knocks 25% off its walls; at no health it is destroyed. Settlers and engineers on their own are captured without a fight. Armies can pillage enemy roads.
- Until savages (step 9) and rival AI (step 12), debug buttons place raider armies, camps and towns to fight. Raiders never move.

### Unit XP (veterancy)

- Units gain XP from every fight, more from wins, doubled in winter.
- A unit with enough XP rises a tier, if that tier's tech is unlocked.

### After a battle

The winner chooses what to do with a defeated army's commander:

- **Ransom** for gold
- **Execute** for morale
- **Interrogate** for information or technology

## 11. Commanders and officers

Every army is led by a commander whose bonus grows with level. Officers chain beneath them, and the bonuses stack, so one army can become legendary but also one starved supply line from disaster.

### Generals and lieutenants (Arlo, Dec 12)

In play, a commander is called a general and an officer a lieutenant. Every army has a general, and no army exists without one.

- **Army size grows with experience.** A general's level caps how many units the army holds. Placeholder: 2 units at level 1, one more per level, 6 at level 5.
- **Lieutenants come with levels.** A general who levels up far enough gains a lieutenant (level 5, as in the officer chain below).
- **Lieutenants split off.** A lieutenant can take some of the army and lead it as a smaller army of its own, with a cap set by the lieutenant's level.

### Commanders

- Drawn from a limited **commander pool** that grows every spring.
- Have XP, rank and level.
- Each has one bonus type, which grows as they level. Examples: a unit type, attacking cities, defending cities, economy, morale.
- Some have skills that hide their army's morale or stamina from enemy battle previews.

### Officer chain

1. A commander reaching level 5 gains an officer.
2. That officer reaching level 5 gains their own officer.
3. And so on down the chain. All bonuses stack.

It is a chain, not a tree. A long chain puts all your eggs in one basket.

**Splitting:** officers can be split off to lead separate armies, spreading risk at the cost of the stacked bonus.

### XP

- Small amount every turn.
- Every fight gives XP; wins give more.
- All XP gains doubled in winter.

### Risk

- When an army is defeated, the winner can ransom, execute or interrogate its commander (section 10).
- Killing commanders is a primary bounty target (section 12).

## 12. Bounty purse

Players pay gold into a shared bounty purse and name targets. Anyone who kills those targets claims a payout: other players, AI, mercenaries, even city states.

### Rules

- **Targets:** armies, cities, players, or specific commanders (commanders are a primary target).
- **Payouts:** per kill and per district destroyed. Damage alone pays nothing; only casualties count.
- **Tier scaling:** killing higher-tier units pays a higher percentage of the purse.
- **Purse size:** the fuller the purse, the more each bounty pays and the harder it is pursued.
- **Funders cannot claim** their own bounties.
- **Funders are public** by default. A "sneaky" tech path makes them anonymous.

### Interactions

- Mercenaries hunt the richest bounties.
- Executing a high-level commander could raise bounties against you (open question).
- Ravaging cities could anger city states into funding bounties (open question).

### Built in step 10 (Dec 17, placeholder numbers in data/bounties.json and data/mercenaries.json)

- Bounties go on a faction, one of its generals or one of its cities. Each target has one pot that any funder adds to (25 or 100 gold at a time, 20 to open one).
- Each enemy unit killed pays 10% of the pot, x1.5 per tier above 1. Wiping out a target general's army pays the general's whole pot. Taking or plundering a target city pays its whole pot; any city of a faction with a faction bounty pays 30%. Ravaging a target faction's improvement pays 5%. A pot under 2 gold closes.
- Funders, the target's own side and savages can't claim. Funders are public. When a target is gone, the rest goes back to the funders.
- Mercenaries: 3 war camps away from cities and lairs send out companies of 3 units (growing to 6) from turn 6. Free companies hunt the richest bounty they can reach, ravage, and plunder cities instead of taking them.
- Any side can hire a free company within 3 tiles of its city or army: 20 gold per unit (more for higher tiers and captains), 12 turns, 1 gold per unit each turn. Unpaid or out of contract, they leave. Hired companies keep to themselves (no splitting or swapping units) and don't use supply.
- Rebel bands become free companies after their turns as savages, keeping their units and tiers.
- Not yet: anonymous funders, payouts per district destroyed, AI sides posting bounties.

## 13. Tech tree

Built Dec 19 (build step 13). All numbers are placeholders in data/techs.json.

Arlo, Dec 19: "We will obviously need a research tile, an academy then when you morph 3 it becomes a university. We should have 3 different lines with different choices, military, trade, production."

### Research

- **Where it comes from:** every city makes a little (the capital 2, every city 0.5). Most comes from academies, a district that makes 3 research.
- **University:** three academies that touch each other merge into a university, like the other districts. A university makes 1.5 times as much as the three academies, plus 3 more.
- **Modifiers:** research is multiplied by the city's pace and morale, like other output, and by research techs.
- **Spending:** research is shared by the whole kingdom. Each turn it goes into the tech you picked, and spare points carry over to the next one. With nothing picked, points wait in a pool of up to 200.
- **Rivals and city states** research too. They pick the cheapest open tech.

### How the tree opens

- There are three lines (military, trade and production), each with six tiers of two techs.
- Tier 1 is open from the start. A tier opens once you know either tech of the tier below in the same line.
- Some techs also need an earlier one. For example, Black steel needs Tempered steel.
- Every tech can be learned in the end, so the choice is which comes first.
- **Cost:** 20 × 1.6^(tier - 1). That is 20, 32, 51, 82, 131 and 210 for tiers 1 to 6.

### Military line

| Tier | Choice A | Choice B |
|---|---|---|
| 1 | Drill grounds: the training grounds district | War shipwrights: war galleys and transports |
| 2 | Tempered steel: tier 2 infantry, cavalry and galleys | Fletching and torsion: tier 2 ranged, siege and ballista ships |
| 3 | Black steel: tier 3 of the same | Great engines: tier 3 of the same |
| 4 | Ballista decks: ballista ships | Veteran cadres: units gain 50% more experience and start one rank higher |
| 5 | Masterwork arms: tier 4, and every unit defends 10% better | Doom engines: tier 4, and every unit attacks 10% harder |
| 6 | Legend forging: tier 5 | Hellfire engines: tier 5 |

Unit tiers come in two chains. Melee covers infantry, cavalry and war galleys, and missile covers ranged, siege and ballista ships. Each tier is still ×1.5 health and damage.

### Trade line

| Tier | Choice A | Choice B |
|---|---|---|
| 1 | Coinage: +10% gold | Merchant carts: trade carts, 2 merchant routes |
| 2 | Market charters: markets +2 gold, kinder market prices | Road wardens: roads cost 40% less, caravans arrive a turn sooner |
| 3 | Merchant fleets: trade ships, 1 more route | Guild halls: routes pay 25% more |
| 4 | Banking houses: +15% gold | Granary ledgers: 25% more food storage |
| 5 | Trade league: 2 more routes | Caravan guilds: standing caravans carry 50% more and arrive a turn sooner |
| 6 | Merchant princes: routes pay 50% more | Grand exchange: kinder prices again, +10% gold |

### Production line

| Tier | Choice A | Choice B |
|---|---|---|
| 1 | Irrigation: farms +1 food | Masonry: mines +1 stone |
| 2 | Tool making: +10% production | Lumbercraft: lumber camps +1 wood, clearing a turn faster |
| 3 | Higher learning: academies +1 research, +10% research | Engineering corps: engineers build 25% faster |
| 4 | Guild workshops: manufacturing +2 production | Master builders: merged buildings ×1.75 instead of ×1.5 |
| 5 | Water mills: +15% production | Printing press: +25% research |
| 6 | Foundries: +25% production | Black alchemy: +20% wood and stone |

### Navy

Arlo, Dec 19: "navy, melee ships, ranged ships, transport, worker boat and trade ships."

- **War galley (melee ship):** moves 4. It beats ballista ships.
- **Ballista ship (ranged ship):** moves 3. It hits hard (×1.5 attack) and breaks easily (×0.8 defence).
- **War fleets:** each new warship puts to sea as a war fleet on the nearest water. Fleets side by side can join, up to 4 ships. Fleets fight other ships at sea, and armies on land can't strike them. Ships need no supply.
- **Transport:** carries one army. The army moves next to the transport and boards, and the transport sails. Right-clicking land next to the transport puts the army ashore, and the army can move again next turn. If the transport is sunk, its units are lost and the general goes home.
- **Worker boat:** unchanged. It builds docks, fisheries and pearl farms, and three docks in a row still make a shipyard.

### Merchant routes

Arlo, Dec 19: "We should also have trade carts."

- A trade cart (by land) or trade ship (by water) goes to another city: yours, a city state's or a rival's at peace. It opens a merchant route from the city that trained it and is used up.
- A route pays gold every turn. The amount is (2 + 0.25 per tile of distance, up to 24 tiles), ×1.5 when the other city is foreign, and ×1.5 for a trade ship.
- A foreign partner gets half as much too.
- Research sets how many routes you can run. A route closes if either city changes hands or the sides go to war.
- Caravans between your own cities are separate. They still move food and manpower on roads.

### Ranks and training grounds

Arlo, Dec 19: "Each unit should rank 1-12 so a tier 1 unit at rank 8 should be an equal to a tier 2? There should be a training grounds we can build in order to train our troops."

- **Ranks:** experience raises a unit's rank from 1 to 12, and each rank is ×1.06 health and damage.
  - Rank 8 is ×1.50, which matches one tier up.
  - Rank 12 is ×1.90, about halfway between tiers 2 and 3.
  - A unit's tier never changes after training. Higher tiers come only from research.
- **Stacking:** every multiplier multiplies the others: tier × rank × general bonus (+4% a level) × tech attack or defence × morale and the rest.
- **XP needed** (total): 3, 7, 12, 18, 25, 33, 42, 52, 63, 75 and 88 for ranks 2 to 12. A battle gives 2, plus 2 more for a win, doubled in winter.
- **Training grounds** (district, needs Drill grounds): units trained in its city start at rank 3. The city's reserve drills 2 XP a turn, up to rank 4.
- **War college:** three training grounds merge into a war college. Units start at rank 5 and drill 4 XP a turn, up to rank 7.

### Not yet

- Logistics (supply radii and camps).
- Espionage.
- Transcendence and victory conditions.
- Race-specific branches (section 5).
- Ships attacking the coast.
- Splitting fleets.

## 14. Victory conditions

Three confirmed routes to victory, with room for more. Which ones are enabled is likely set in game setup.

| Victory | How you win | Status |
|---|---|---|
| Conquest | Defeat all other players' armies | Confirmed |
| Transcendence | Build a gateway to transcend reality (like Civ 5's spaceship) | Confirmed |
| Diplomacy | Be declared world leader | Confirmed; mechanics to design |
| Purge | Destroy every savage lair on the map | Suggested |

## 15. Technical architecture and build order

Build in playable layers, committing to git after each one works, and keep all tunable numbers in data files.

### Architecture principles

- **Engine:** Godot. PC first, exporting to Android later.
- **Data-driven:** races, units, tiers, districts, techs, seasonal multipliers and balance numbers live in config files, not code.
- **Simulation separate from display:** game rules run without the UI, which makes AI-vs-AI testing and balance simulations possible.
- **Debug mode:** reveal all values, skip turns, spawn units, and run AI-vs-AI games for balance testing.
- **Project memory for Claude Code:** keep this doc plus a CLAUDE.md with architecture and conventions in the repo.
- **PC UI first:** mouse and keyboard (left-click selects, right-click moves, keys for the round and actions). Touch controls keep working so the Android port starts from a working base; a 4X game has a lot of information to fit on a phone screen.

### Build order

1. Hex map, tile data and season flipping
2. One city: resources, food balance, storage cap
3. Pace, rations, stamina and morale for cities
4. City expansion: Settlers found cities; Engineers build adjoining districts, farms and mines over several rounds
5. Combat units and armies led by generals, city reserves, reinforcements, combat engineers, military camps and movement
6. Supply network: radius, camps, roads overlay, connectivity check, starvation
7. Auto-resolved combat with the battle preview
8. Lieutenants and splitting armies, general bonuses, the general pool and battle XP
9. Savages and lair spawning
10. Mercenaries and the bounty purse
11. City states (mini-AI)
12. Rival player AI
13. Tech tree depth and victory conditions (tech tree, navy, merchant routes, ranks and training grounds built Dec 19; victory not yet)
14. Art, audio and polish
15. Additional races, then Grey Aliens

### Step 5 plan: armies led by generals

Step 5 puts armies on the map: units trained in cities, generals who lead them, and camps to station them in. Fighting waits for step 7, so armies move and gather but can't attack yet. Each piece below is one pull request with its own tests, and every number goes in data files as a placeholder.

1. **Combat units and the city reserve (built Dec 12).** Infantry, cavalry, ranged and siege at tier 1, with tiers 2 to 5 in the data but locked until military tech. Tier 1 is 100 health and 10 damage, plus 50% per tier. Training costs food, gold and manpower, and finished units wait in the city's reserve, listed on a new Military tab. Placeholder art: the baked KayKit knight, rogue and mage.
2. **Generals and armies (built Dec 13).** Each faction starts with one general, and cities can hire more from a small pool for gold. In a city, a general forms an army from reserve units up to their cap (2 at level 1, one more per level, 6 at level 5). The army is one piece on the map, one per tile, moving at its slowest unit's speed. Units can go back to the reserve when the army is in a city. Generals gain a little XP each round and level up.
3. **Reinforcements (built Dec 13).** A city sends reserve units to a named army. They travel as a detachment with no general that can't fight, and join the army when they reach its tile, if it has room under the cap.
4. **Combat engineers and military camps (built Dec 13).** Combat engineers train like other units and build a camp on a tile over several rounds, and repair damaged ones. Units can be stationed at a camp as its garrison. Camp stores and supply lines come in step 6.
5. **Army orders and display (built Dec 13).** Movement range and a path preview for armies, march orders that carry an army over several rounds, an army panel (general, level, units, cap, moves), Tab and Shift+Tab cycling, and armies blocked from entering other factions' armies, cities and camps until step 7.

**What stays in step 8:** lieutenants gained at level 5 and splitting off to lead smaller armies, the officer chain's stacked bonuses, each general's bonus type, the pool growing every spring, and XP from battles (doubled in winter). Ransom, execute and interrogate come with combat in step 7 or 8.

**Step 8 (built Dec 15, placeholders).** Each general has one bonus that grows by level: a unit type (+4% hits a level), city assault, defence (+4% a level) or morale (6% smaller battle morale losses a level). Reaching level 5 brings a level 1 lieutenant once; a lieutenant who reaches 5 gains their own, and the chain's bonuses add up. A lieutenant can split off with up to their own cap of the army's units to a tile next to it. Two armies side by side can join if the units fit; the joining general becomes a lieutenant if the chain has room, or goes home. A general waiting in a nearby city can be appointed to an empty place. Battles give generals 3 XP and 3 more for a win, and units 2 and 2, all doubled in winter. The hiring pool gains one name each spring turn, up to 6. Units save XP toward their next rank (step 13 replaced rising a tier with ranks 1-12). Not yet: ransom, execute and interrogate.

### Biggest risks

- **Rival AI:** the hardest part by far. Start dumb-but-functional and improve over time.
- **Balance:** many multipliers stacking. Lean on simulations and playtesting.
- **Art volume:** four seasonal versions of every terrain.

## 16. Open questions

Tick these off as they are decided.

**Economy and cities**

- [x] Do cities build districts, farms and mines directly, or do they need civilian engineers? **Engineers build them (Arlo, Dec 10).**
- [ ] Engineers: training cost, whether they cost population (step 4: no), and how many rounds each improvement takes
- [ ] Can a city train more than one unit at a time? (Step 4: one at a time.)
- [ ] Settlers: training cost, how many people they carry, minimum distance between cities
- [ ] Do Settlers eat food while travelling, and can they starve?
- [x] Can Settlers also build farms and mines, or only found cities? **Only found cities; Engineers build.**
- [ ] Population shrink rate when food hits zero (suggested 10% per turn)
- [ ] Full district list and costs (so far: entertainment, market, manufacturing)
- [ ] Production numbers: base, per person, manufacturing bonus, and the work each unit and improvement needs
- [ ] Should several Engineers jobs for one city share its production, or each get all of it (current placeholder)?
- [ ] Starting resources and storage caps
- [x] How far does a city's control reach? **2 tiles; grows a ring per 2 new people at high morale, or bought with gold (Arlo, Dec 11).**
- [ ] Border numbers: what counts as high morale (placeholder 110, was 120), the gold price per ring, and the widest a border can grow (placeholder 5)
- [x] Which claimed tiles does a city work? **One per citizen, the centre free, with a Citizens tab to move them (Arlo, Dec 11).**
- [x] With normal rations, morale tops out around 115, under the 120 border-growth line, so borders only grow on their own with extra rations or an entertainment district. Lower the line, or keep it? **Lowered to 110 (Dec 12).**

**Stamina and morale**

- [ ] Exact pace and ration numbers
- [ ] Does 0 morale mean 0 output, or is there a floor?
- [ ] Rebellion chance formula below 50 morale
- [ ] Values of x: tiles moved before morale cost, turns stationary before morale loss, stamina per tile

**Logistics**

- [ ] Camp build and fortify costs
- [ ] Camp storage amounts
- [ ] Do pillaged roads need rebuilding or recover on their own?
- [ ] Pillage trade-offs (ravaged duration, grievances)
- [ ] Later: road capacity and transit time?

**Combat and commanders**

- [x] Siege unit's place in the rock-paper-scissors **Strong against walls and camps, weak against units (Dec 12).**
- [x] Base stats per tier **Tier 1 is 100 health and 10 damage, plus 50% per tier (placeholder, Dec 12).**
- [x] Does an army need a general? **Yes, every army has one, and its level caps the army at up to 6 units (Arlo, Dec 12).**
- [ ] Unit cost per type and tier in food, gold and manpower, and move points per type
- [ ] How many generals a faction starts with, the hiring cost, and how big the pool is
- [ ] Units per level: placeholder is 2 at level 1, one more per level, 6 at level 5
- [ ] Can a reinforcement detachment be attacked or caught on the way, and how many units can a camp garrison hold?
- [ ] Commander bonus list and growth per level
- [ ] Commander pool size and spring growth
- [ ] Does executing a commander raise bounties against you?

**Factions**

- [ ] Rebellion: how many turns as savages before becoming mercenaries? Do rebels keep their units and tiers? Can the original owner reclaim them? (Step 10 placeholder: savage_rounds turns, they keep units and tiers, and the old owner can hire them like any company.)
- [ ] Can players hire mercenaries directly? (Step 10 placeholder: yes, near your city or army, for a contract.)
- [ ] City-state diplomacy and trade rules
- [ ] Do savage spawns change with the seasons (e.g. werewolves in winter)?
- [ ] With three months per season: how much should per-month morale drift, food storage and commander pool growth be? Should the player get any warning of a long winter?

**Seasons and victory**

- [ ] Winter upside: frozen rivers and lakes passable?
- [ ] Which resources or events are season-only?
- [ ] Diplomacy victory mechanics
- [ ] Add Purge victory?

**Races**

- [ ] Design Elves, Orcs and Dwarves using the race template
- [ ] Grey Aliens: biomass amounts, build costs, mothership repair path
