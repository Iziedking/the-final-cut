# take_loop_device: runs the film. Take -> Notes -> Edit, for Takes takes.
# All rules come from director_core. This device only listens to the
# level (zones, buttons) and changes it (barriers, teleport, HUD).

using { /Fortnite.com/Devices }
using { /Verse.org/Simulation }
using { /UnrealEngine.com/Temporary/Diagnostics }
using { /UnrealEngine.com/Temporary/SpatialMath }
using { /Fortnite.com/Characters }

DirectorText<localizes>(S:string):message = "{S}"

take_loop_device := class(creative_device):

    # The three sets. Entering a set's zone records it as the take's route.
    @editable ZoneA:mutator_zone_device = mutator_zone_device{}
    @editable ZoneB:mutator_zone_device = mutator_zone_device{}
    @editable ZoneC:mutator_zone_device = mutator_zone_device{}

    # The wall that slides in when the Director cuts a set.
    @editable BarrierA:barrier_device = barrier_device{}
    @editable BarrierB:barrier_device = barrier_device{}
    @editable BarrierC:barrier_device = barrier_device{}

    # The stunt shutters: one per set, slamming open and shut during a take.
    # The more you run a set, the faster its shutter (the Director's edits
    # stay on the film).
    @editable ShutterA:barrier_device = barrier_device{}
    @editable ShutterB:barrier_device = barrier_device{}
    @editable ShutterC:barrier_device = barrier_device{}

    # Reaching the mark wraps the take (the player wins it).
    @editable MarkZone:mutator_zone_device = mutator_zone_device{}

    # The crew's sightlines. Walking into one is a CUT (no damage, no elimination).
    # Unused slots can stay empty.
    @editable CrewZone1:mutator_zone_device = mutator_zone_device{}
    @editable CrewZone2:mutator_zone_device = mutator_zone_device{}
    @editable CrewZone3:mutator_zone_device = mutator_zone_device{}

    # Sends the stunt double back to first positions.
    @editable StartTeleporter:teleporter_device = teleporter_device{}

    # Notes-phase slates: "Next take I go through A / B / C". Optional.
    @editable ClaimA:button_device = button_device{}
    @editable ClaimB:button_device = button_device{}
    @editable ClaimC:button_device = button_device{}

    @editable Hud:hud_message_device = hud_message_device{}
    # The always-on goal line at the top of the screen ("what do I do now?").
    @editable ObjectiveHud:hud_message_device = hud_message_device{}

    # Instant feedback that works with voice chat off.
    @editable Music:audio_player_device = audio_player_device{}
    @editable CutSfx:audio_player_device = audio_player_device{}
    @editable WrapSfx:audio_player_device = audio_player_device{}
    @editable ShutterSfx:audio_player_device = audio_player_device{}
    # Ends the match after the credits.
    @editable EndGame:end_game_device = end_game_device{}

    @editable Takes:int = 5
    @editable TakeSeconds:float = 45.0
    @editable NotesSeconds:float = 12.0

    # Test only: the game plays itself (teleports the player through sets,
    # crew zones and the mark, and makes slate promises) so the whole loop
    # can be checked from the logs. Must be off in the submitted build.
    @editable AutoPilot:logic = false

    var Records:[]take_record = array{}
    var Open:[]route = array{}
    var CurrentRoute:?route = false
    var TakeLive:logic = false
    # The claim made in the last notes phase and whether it was believed;
    # stored on the next take's record.
    var PendingClaim:?route = false
    var PendingBelieved:logic = false
    # The set the Director is secretly waiting on this take, if any.
    var Ambush:?route = false
    var WasAmbushed:logic = false
    var CurrentTake:int = 0
    CutSignal:event() = event(){}
    Voice:director_voice = director_voice{}

    OnBegin<override>()<suspends>:void =
        ZoneA.AgentEntersEvent.Subscribe(OnEnterA)
        ZoneB.AgentEntersEvent.Subscribe(OnEnterB)
        ZoneC.AgentEntersEvent.Subscribe(OnEnterC)
        for (Zone : array{CrewZone1, CrewZone2, CrewZone3}):
            Zone.AgentEntersEvent.Subscribe(OnCaught)
        BarrierA.Disable()
        BarrierB.Disable()
        BarrierC.Disable()
        OpenShutters()
        # The old start pad re-teleported a player standing on it and pinned
        # them in place; positions are now set directly (ResetToStart).
        StartTeleporter.Disable()
        set Open = AllRoutes()
        Voice.Bind(Self)
        Actor := WaitForActor()
        Music.Play()
        Voice.JoinSet(Actor)
        ShowRules(Actor)
        var TakeNumber:int = 1
        loop:
            if (TakeNumber > Takes):
                break
            RunTake(Actor, TakeNumber)
            if (TakeNumber < Takes):
                NotesAndEdit(Actor)
            set TakeNumber += 1
        ShowEndCard(Actor)

    # The goal line at the top of the screen. Shown until replaced.
    Objective(Actor:agent, Text:string):void =
        ObjectiveHud.Show(Actor, DirectorText(Text), ?DisplayTime := 0.0)

    # THE FINAL CUT: the story, told by the Director in its own voice, with
    # the title on screen. No rules wall: the rest is taught as you play.
    # Skipped by the test autopilot.
    ShowRules(Actor:agent)<suspends>:void =
        if (AutoPilot?):
            return
        ResetToStart(Actor)
        Objective(Actor, "THE FINAL CUT  -  Last night of shooting. Listen to the Director.")
        Hud.Show(Actor, DirectorText("THE FINAL CUT"), ?DisplayTime := 5.0)
        Voice.Shout("You are meeting your stunt double on the last night of shooting your final film. In two or three punchy sentences under 45 words: say this is your last picture, the studio wants it done tonight, the double must nail five stunts on your three sets, the saloon, the starship and the haunted house, or be cut from the film forever. Warn that you never forget a trick.")
        Sleep(14.0)

    # What to do this take, said by the Director and kept on screen.
    TakeBrief(TakeNumber:int):string =
        if (TakeNumber = 1):
            "REHEARSAL  -  Run ONE set: A Saloon, B Starship or C Haunted House. Dodge the crew (green), time the shutter, reach THE MARK."
        else if (TakeNumber >= Takes):
            "THE FINAL CUT - Last take. Every set is at full heat and the Director is waiting on one. Make the mark."
        else:
            "TAKE {TakeNumber} OF {Takes} - The Director is waiting on one set. Pick another, run it to THE MARK. Repeated sets get harder."

    # First positions: just in front of the slates, facing the sets.
    ResetToStart(Actor:agent):void =
        Spot := vector3{X := 150.0, Y := 0.0, Z := 100.0}
        if (Character := Actor.GetFortCharacter[], Character.TeleportTo[Spot, IdentityRotation()]):
            Print("Actor back on first positions.")
        else:
            Print("Could not move the actor to first positions.")

    WaitForActor()<suspends>:agent =
        loop:
            if (Player := GetPlayspace().GetPlayers()[0]):
                return Player
            Sleep(0.5)

    RunTake(Actor:agent, TakeNumber:int)<suspends>:void =
        set CurrentTake = TakeNumber
        set WasAmbushed = false
        ResetToStart(Actor)
        set CurrentRoute = false
        set TakeLive = true
        Objective(Actor, TakeBrief(TakeNumber))
        Hud.Show(Actor, DirectorText("TAKE {TakeNumber}  -  ACTION!"), ?DisplayTime := 3.0)
        if (TakeNumber = 1):
            Voice.Shout("Shout to your stunt double, under 25 words: this is the rehearsal, pick one of the three sets ahead, run it to the mark at the far end, and stay out of sight of your crew. Then shout ACTION!")
        else if (TakeNumber >= Takes):
            Voice.Shout("Shout \"Final take! ACTION!\" and one line under 10 words that this take decides whose film it is.")
        else:
            Voice.Shout("Shout \"Take {TakeNumber}! ACTION!\" like a demanding film director, and add one short warning under 10 words.")
        if (AutoPilot?):
            spawn{AutoRun(Actor, TakeNumber)}
        Outcome:take_outcome = race:
            block:
                MarkZone.AgentEntersEvent.Await()
                take_outcome.Wrapped
            block:
                CutSignal.Await()
                take_outcome.Cut
            block:
                Sleep(TakeSeconds)
                take_outcome.Cut
            block:
                # Never finishes; stops when the take ends.
                RunShutters()
                take_outcome.Cut
        OpenShutters()
        set TakeLive = false
        Print("Take {TakeNumber} ended: {if (Outcome = take_outcome.Wrapped) {"wrapped"} else {"cut"}}")
        if (Outcome = take_outcome.Wrapped):
            WrapSfx.Play()
        else:
            CutSfx.Play()
        if (Outcome = take_outcome.Wrapped):
            Voice.Shout("Shout \"That's a wrap!\" and praise the stunt in under 10 words, like a hard-to-please film director.")
            Hud.Show(Actor, DirectorText("THAT'S A WRAP on take {TakeNumber}!"), ?DisplayTime := 3.0)
        else if (WasAmbushed?, Hit := CurrentRoute?):
            Voice.Shout("Shout: \"CUT! I knew you'd run {RouteName(Hit)}!\" Say nothing else.")
            Hud.Show(Actor, DirectorText("CUT! The Director was waiting on {SetTitle(Hit)}. He read you."), ?DisplayTime := 3.0)
        else:
            Voice.Shout("Shout at your stunt double, loud and theatrical: \"CUT! Back to first positions!\" Say nothing else.")
            Hud.Show(Actor, DirectorText("CUT! Back to first positions."), ?DisplayTime := 3.0)
        if (Taken := CurrentRoute?):
            set Records += array:
                take_record:
                    TakeNumber := TakeNumber
                    Route := Taken
                    Outcome := Outcome
                    ClaimedRoute := PendingClaim
                    Believed := PendingBelieved
                    Ambushed := WasAmbushed
        Print(MemoryText(Records))
        # Only now does the Director reveal whether it believed the promise.
        if (Claimed := PendingClaim?):
            Sleep(3.0)
            if (PendingBelieved?):
                Hud.Show(Actor, DirectorText("DIRECTOR: I believed you about {RouteName(Claimed)}."), ?DisplayTime := 4.0)
            else:
                Hud.Show(Actor, DirectorText("DIRECTOR: I never bought {RouteName(Claimed)}."), ?DisplayTime := 4.0)
            Sleep(4.0)
        set Ambush = false
        ResetToStart(Actor)

    NotesAndEdit(Actor:agent)<suspends>:void =
        # A cut lasts one take: every set reopens before the Director picks
        # the next cut, so the player always has a real choice to bluff.
        BarrierA.Disable()
        BarrierB.Disable()
        BarrierC.Disable()
        set Open = AllRoutes()
        Objective(Actor, "NOTES  -  The Director is reviewing your take. Listen.")
        Hud.Show(Actor, DirectorText("The Director is reviewing the take..."), ?DisplayTime := 3.0)
        Memory := MemoryText(Records)
        var LastTake:string = "no set was used"
        if (LastRecord := Records[Records.Length - 1]):
            set LastTake = MemoryText(array{LastRecord})
        # What the Director has learned is always on screen, voice or not.
        Hud.Show(Actor, DirectorText("DIRECTOR: {LearnedNote(Records)}"), ?DisplayTime := 8.0)
        # The Director speaks the notes (voice plus subtitles). If it can't,
        # the model's note (or the template line) goes on the HUD instead.
        Spoken := Voice.SpeakNotes(Memory, LastTake, 12.0)
        if (not Spoken?):
            NoteLine := Voice.Notes(Memory, LastTake, DirectorText("{FallbackNote(Records, false)} Which set next?"))
            Hud.Show(Actor, NoteLine, ?DisplayTime := 5.0)
            Sleep(5.0)
        Objective(Actor, "PROMISE - Hold TALK and tell the Director your next set, or press E at a slate. He will wait on ONE set next take. Make him guess wrong.")
        Hud.Show(Actor, DirectorText("Which set next? Tell me... or promise at the slates."), ?DisplayTime := NotesSeconds)
        set Voice.Listening = true
        Claim:?route = race:
            block:
                Said := Voice.PromiseEvent.Await()
                option{Said}
            block:
                ClaimA.InteractedWithEvent.Await()
                option{route.A}
            block:
                ClaimB.InteractedWithEvent.Await()
                option{route.B}
            block:
                ClaimC.InteractedWithEvent.Await()
                option{route.C}
            block:
                Sleep(NotesSeconds)
                false
            block:
                AutoClaim()
        set Voice.Listening = false
        # The model answers believe-or-doubt; director_core's lie rate is
        # the fallback (decisions D4, D5). Verse picks the cut.
        var Believed:logic = false
        if (C := Claim?):
            Hud.Show(Actor, DirectorText("The Director is thinking..."), ?DisplayTime := 6.0)
            # AutoPilot uses the rule-based answer so the test is repeatable.
            if (AutoPilot?):
                set Believed = FallbackBelieve(Records)
            else:
                set Believed = Voice.Believe(Memory, RouteName(C), ClaimCount(Records), LieCount(Records), FallbackBelieve(Records))
        set PendingClaim = Claim
        set PendingBelieved = Believed
        # No closed doors: the Director secretly waits on one set. Entering
        # it first is an instant CUT. Believe or doubt stays hidden until
        # the take is over.
        Cut := ChooseCut(Records, Open, Claim, Believed)
        set Ambush = Cut
        ClaimLog := if (C := Claim?) {RouteName(C)} else {"none"}
        BelieveLog := if (Believed?) {"yes"} else {"no"}
        AmbushLog := if (A := Cut?) {RouteName(A)} else {"none"}
        Print("Notes: claim={ClaimLog} believed={BelieveLog} ambush={AmbushLog}")
        # The set they just ran gets re-dressed: its shutter is now faster.
        var ReDress:string = ""
        if (LastRun := Records[Records.Length - 1]):
            set ReDress = " I've re-dressed {RouteName(LastRun.Route)}: its shutter is faster now."
        Voice.Shout("Say this in your own words, under 18 words: \"Noted. I'll be waiting on one of my sets.{ReDress}\"")
        Hud.Show(Actor, DirectorText("DIRECTOR: Noted. I'll be waiting on one set. Guess which.{ReDress}"), ?DisplayTime := 5.0)
        Sleep(5.0)

    # Heat: how many takes went through a set, capped at 3.
    # The final take is at full heat everywhere.
    Heat(R:route):int =
        N := RouteCount(Records, R)
        if (CurrentTake >= Takes) then 3 else if (N > 3) then 3 else N

    OpenShutters():void =
        ShutterA.Disable()
        ShutterB.Disable()
        ShutterC.Disable()

    RunShutters()<suspends>:void =
        sync:
            CycleShutter(ShutterA, route.A, 0.0)
            CycleShutter(ShutterB, route.B, 1.1)
            CycleShutter(ShutterC, route.C, 2.2)

    # Shut for longer and open for less as the set heats up:
    # heat 0 is shut 1.2 s / open 2.6 s; heat 3 is shut 3.0 s / open 1.4 s.
    CycleShutter(Shutter:barrier_device, R:route, Offset:float)<suspends>:void =
        H := Heat(R) * 1.0
        ShutSeconds := 1.2 + 0.6 * H
        OpenSeconds := 2.6 - 0.4 * H
        Sleep(Offset)
        loop:
            Shutter.Enable()
            if (R = route.B):
                ShutterSfx.Play()
            Sleep(ShutSeconds)
            Shutter.Disable()
            Sleep(OpenSeconds)

    CloseRoute(R:route):void =
        case (R):
            route.A => BarrierA.Enable()
            route.B => BarrierB.Enable()
            route.C => BarrierC.Enable()

    Times(N:int):string =
        if (N = 0) then "zero times" else if (N = 1) then "once" else if (N = 2) then "twice" else "{N} times"

    ShowEndCard(Actor:agent)<suspends>:void =
        Summary := Summarize(Records)
        Verdict := "{WhoseCut(Summary, Takes)}. You won {Summary.PlayerTakes} of {Takes} takes. You fooled me {Times(Summary.Fooled)}. I read you {Times(Summary.ReadRight)}."
        Print("End card: {Verdict}")
        Objective(Actor, "PREMIERE  -  {WhoseCut(Summary, Takes)}")
        Hud.Show(Actor, DirectorText("THAT'S A WRAP. {Verdict}"), ?DisplayTime := 20.0)
        # The Director says its closing line out loud; if it can't, the
        # model's (or the template) closing line goes on the HUD.
        Spoken := Voice.SpeakClosing(MemoryText(Records), Verdict, 15.0)
        if (not Spoken?):
            Closing := Voice.ClosingNote(MemoryText(Records), Verdict, DirectorText("Not bad, kid. Next time, read the script."))
            Sleep(6.0)
            Hud.Show(Actor, Closing, ?DisplayTime := 20.0)
        # A real ending: credits, then the match ends.
        Sleep(20.0)
        Hud.Show(Actor, DirectorText("Roll credits. Thanks for playing."), ?DisplayTime := 5.0)
        Sleep(4.0)
        EndGame.Activate(Actor)

    OnEnterA(Agent:agent):void = MarkRoute(Agent, route.A)
    OnEnterB(Agent:agent):void = MarkRoute(Agent, route.B)
    OnEnterC(Agent:agent):void = MarkRoute(Agent, route.C)

    # The first set entered during a live take is that take's route. The
    # Director reacts, and the goal line updates.
    MarkRoute(Agent:agent, R:route):void =
        if (TakeLive?, not CurrentRoute?):
            set CurrentRoute = option{R}
            Print("Route seen: {RouteName(R)}")
            if (A := Ambush?, A = R):
                set WasAmbushed = true
                Print("Ambush sprung on {RouteName(R)}")
                CutSignal.Signal()
            else:
                Objective(Agent, "ON {SetTitle(R)}  -  Keep going to THE MARK. Stay out of the crew's sight (green).")

    SetTitle(R:route):string =
        case (R):
            route.A => "THE SALOON"
            route.B => "THE STARSHIP"
            route.C => "THE HAUNTED HOUSE"

    OnCaught(Agent:agent):void =
        if (TakeLive?):
            CutSignal.Signal()

    # ---- Test autopilot (AutoPilot = true only) ----

    # Odd takes: enter a set, then get caught by that lane's crew.
    # Even takes: enter a set, then reach the mark. The set keeps the
    # last promise on takes 2 and 4 and breaks it on takes 3 and 5.
    AutoRun(Actor:agent, TakeNumber:int)<suspends>:void =
        Sleep(4.0)
        var R:route = route.B
        if (Mod[TakeNumber, 2] = 0):
            # Even takes: dodge the ambush and the promised set, make the mark.
            for (O : AllRoutes()):
                if (not IsExcluded[Ambush, O], not IsExcluded[PendingClaim, O]):
                    set R = O
        else if (TakeNumber > 1, A := Ambush?):
            # Odd takes after the rehearsal: walk into the ambush.
            set R = A
        Print("AutoPilot take {TakeNumber}: going through {RouteName(R)}")
        AutoTeleport(Actor, SetZone(R))
        Sleep(2.0)
        if (Mod[TakeNumber, 2] = 1):
            AutoTeleport(Actor, LaneCrew(R))
        else:
            AutoTeleport(Actor, MarkZone)

    # Promises a set after the Director's notes: the first open set, or
    # the second one on every other notes phase.
    AutoClaim()<suspends>:?route =
        if (not AutoPilot?):
            Sleep(NotesSeconds + 1.0)
            return false
        Sleep(3.0)
        var Claim:?route = false
        if (First := Open[0]):
            set Claim = option{First}
        if (Mod[Records.Length, 2] = 1, Second := Open[1]):
            set Claim = option{Second}
        if (C := Claim?):
            Print("AutoPilot promises {RouteName(C)}")
        Claim

    SetZone(R:route):mutator_zone_device =
        case (R):
            route.A => ZoneA
            route.B => ZoneB
            route.C => ZoneC

    # CrewZone1 sits in lane B, CrewZone2 in lane A, CrewZone3 in lane C.
    LaneCrew(R:route):mutator_zone_device =
        case (R):
            route.A => CrewZone2
            route.B => CrewZone1
            route.C => CrewZone3

    AutoTeleport(Actor:agent, Target:mutator_zone_device):void =
        Spot := Target.GetTransform().Translation + vector3{X := 0.0, Y := 0.0, Z := 100.0}
        if (Character := Actor.GetFortCharacter[], Character.TeleportTo[Spot, IdentityRotation()]):
            Print("AutoPilot moved the actor.")
        else:
            Print("AutoPilot could not move the actor.")
