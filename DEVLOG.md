# OFF SCRIPT: The Final Cut: dev log (Epic AI MegaJam 2026)


**Day 0, the shelved idea.** Our "director's cut" is an opponent that learns you. It came up in our earlier projects and never shipped as a game. When the theme dropped, we made it literal: an AI film director who studies his stunt double.

**Day 1, rules before AI.** The Director's decisions live in one pure Verse module, `director_core`: route counts, lie rate, who wins. The model never picks the edit. It only talks, and answers one typed question: "do you believe the actor?" Every AI call has a timeout and a template fallback, so the game still plays fully if the model is slow, throttled or moderated.

**Day 2, giving it a voice.** The Director runs on a UEFN Conversations persona with its own voice. It's anchored to an exact take-by-take memory we write ourselves ("Take 3: used the starship, was caught; promised the saloon and broke their word"), so it only talks about things that really happened. A typed action, `record_stunt_promise`, turns "I'm taking the starship" into a promise the game can act on.

**Day 3, set and polish.** We generated props with Hyper3D Rodin and imported them into UEFN. We added a stunt shutter per set that speeds up every time you reuse that set. We also ran unattended autopilot playtests through the UEFN MCP and fixed what they found: the persona inventing promises mid-shout (now it only listens during the promise window), and lines dropped while it was still talking (now they retry).

**Day 4, giving the lie stakes.** An audit found the bluff had no stakes. The Director's cut only closed one of three sets, so you could ignore the promise and still win. So the cut became an ambush. The Director now secretly waits on one set, and believing or doubting your promise decides which one. Walk into it and the take is lost on the spot. It only reveals whether it believed you after the take. The Director's notes now go on screen for players without a mic, and we added music, CUT and WRAP sounds, a full-heat final take, and a real ending.

**What we learned.** Keep the model on a short leash: let it talk and judge, and keep the rules in code. And a lie only matters if it costs something.


