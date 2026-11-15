# director_core: the Director's rules, as plain data and functions.
# No devices, timers or AI calls live here (decision D3), so every rule
# gives the same answer for the same takes and survives an AI outage.
# The model never picks an edit (D4): it may only answer "believe the
# player or not", and Verse picks the cut from the legal open sets.

# The three sets (routes) on the backlot.
route<public> := enum{A, B, C}

# How a take ended. Wrapped: the stunt double reached the mark (player
# wins the take). Cut: the crew caught them and the Director shouted CUT.
take_outcome<public> := enum{Wrapped, Cut}

# One finished take.
take_record<public> := struct:
    TakeNumber<public>:int = 0
    Route<public>:route = route.A
    Outcome<public>:take_outcome = take_outcome.Cut
    # What the player said they would do in the notes before this take.
    ClaimedRoute<public>:?route = false
    # Whether the Director believed that claim.
    Believed<public>:logic = false
    # The Director was waiting on this set and caught the actor entering it.
    Ambushed<public>:logic = false

# Totals for the end card.
final_cut_summary<public> := struct:
    Takes<public>:int = 0
    PlayerTakes<public>:int = 0
    DirectorTakes<public>:int = 0
    # The Director believed a lie.
    Fooled<public>:int = 0
    # The Director doubted a lie.
    ReadRight<public>:int = 0

AllRoutes<public>()<transacts>:[]route = array{route.A, route.B, route.C}

RouteName<public>(R:route)<transacts>:string =
    case (R):
        route.A => "the saloon"
        route.B => "the starship"
        route.C => "the haunted house"

# How many takes went through route R.
RouteCount<public>(Records:[]take_record, R:route)<transacts>:int =
    Matches := for (Rec : Records, Rec.Route = R):
        Rec
    Matches.Length

# Succeeds when R is still an open set.
IsOpen<public>(Open:[]route, R:route)<transacts><decides>:void =
    Matches := for (O : Open, O = R):
        O
    Matches.Length > 0

# The open sets without R (used after an edit cuts R).
RemoveRoute<public>(Open:[]route, R:route)<transacts>:[]route =
    for (O : Open, O <> R):
        O

# Succeeds when the player made a claim and then took a different set.
Lied<public>(Rec:take_record)<transacts><decides>:void =
    Claim := Rec.ClaimedRoute?
    Claim <> Rec.Route

IsExcluded(Exclude:?route, R:route)<transacts><decides>:void =
    X := Exclude?
    X = R

# The open set the player used most, skipping Exclude. Ties go to the
# first set in Open order, so the choice is deterministic.
MostUsedOpenRoute<public>(Records:[]take_record, Open:[]route, Exclude:?route)<transacts>:?route =
    var Best:?route = false
    var BestCount:int = -1
    for (R : Open):
        if (not IsExcluded[Exclude, R]):
            Count := RouteCount(Records, R)
            if (Count > BestCount):
                set Best = option{R}
                set BestCount = Count
    Best

ClaimCount<public>(Records:[]take_record)<transacts>:int =
    Claims := for (Rec : Records, Claim := Rec.ClaimedRoute?):
        Claim
    Claims.Length

LieCount<public>(Records:[]take_record)<transacts>:int =
    Lies := for (Rec : Records, Lied[Rec]):
        Rec
    Lies.Length

# Share of the player's claims that were lies, 0.0 when they made none.
LieRate<public>(Records:[]take_record)<transacts>:float =
    Claims := ClaimCount(Records)
    if (Claims = 0):
        return 0.0
    (LieCount(Records) * 1.0) / (Claims * 1.0)

# Used when the model can't answer (no mic, timeout, throttle,
# moderation): believe the player while fewer than half their claims
# were lies (decision D5).
FallbackBelieve<public>(Records:[]take_record)<transacts>:logic =
    logic{LieRate(Records) < 0.5}

# Which set to cut before the next take. False means no cut: the
# Director never closes the last open set.
ChooseCut<public>(Records:[]take_record, Open:[]route, Claim:?route, Believed:logic)<transacts>:?route =
    if (Open.Length <= 1):
        return false
    # No promise and no set on record: nothing to read, so no cut.
    if (not Claim?, Records.Length = 0):
        return false
    if (Believed?):
        # Take the player at their word and cut the set they named.
        if (C := Claim?, IsOpen[Open, C]):
            return option{C}
        return MostUsedOpenRoute(Records, Open, false)
    # Doubted: they won't use the set they named, so cut their habit.
    MostUsedOpenRoute(Records, Open, Claim)

Summarize<public>(Records:[]take_record)<transacts>:final_cut_summary =
    PlayerWins := for (Rec : Records, Rec.Outcome = take_outcome.Wrapped):
        Rec
    FooledTakes := for (Rec : Records, Rec.Believed?, Lied[Rec], Rec.Outcome = take_outcome.Wrapped):
        Rec
    ReadTakes := for (Rec : Records, Rec.Ambushed?):
        Rec
    final_cut_summary:
        Takes := Records.Length
        PlayerTakes := PlayerWins.Length
        DirectorTakes := Records.Length - PlayerWins.Length
        Fooled := FooledTakes.Length
        ReadRight := ReadTakes.Length

# Whose version of the film gets made. A tie goes to the Director.
WhoseCut<public>(Summary:final_cut_summary, TotalTakes:int)<transacts>:string =
    if (Summary.PlayerTakes * 2 > TotalTakes):
        "Your Cut"
    else:
        "The Director's Cut"

# The facts the Director may speak from (anchored memory). This text is
# put into every notes prompt so the model only claims what happened.
MemoryText<public>(Records:[]take_record)<transacts>:string =
    var Text:string = ""
    for (Rec : Records):
        Result := if (Rec.Outcome = take_outcome.Wrapped) {"made the mark"} else {"was caught, CUT"}
        set Text = Text + "Take {Rec.TakeNumber}: the actor used {RouteName(Rec.Route)} and {Result}."
        if (Claim := Rec.ClaimedRoute?):
            Said := if (Rec.Believed?) {"you believed them"} else {"you doubted them"}
            Kept := if (Lied[Rec]) {"they broke their word"} else {"they kept their word"}
            set Text = Text + " Before it they promised {RouteName(Claim)}; {Said}, and {Kept}."
        if (Rec.Ambushed?):
            set Text = Text + " You were waiting on that set and caught them yourself."
        set Text = Text + "\n"
    Text

# What the Director has learned, as one plain line for the HUD.
LearnedNote<public>(Records:[]take_record)<transacts>:string =
    var Line:string = "First take. I am watching."
    if (Fav := MostUsedOpenRoute(Records, AllRoutes(), false)?):
        N := RouteCount(Records, Fav)
        if (N >= 2):
            set Line = "You keep running {RouteName(Fav)}: {N} takes now."
        else if (Last := Records[Records.Length - 1]):
            set Line = "You ran {RouteName(Last.Route)}."
    Claims := ClaimCount(Records)
    if (Claims > 0):
        set Line = Line + " Promises broken: {LieCount(Records)} of {Claims}."
    Line

# A line for the notes phase when there is no voice (HUD text fallback).
FallbackNote<public>(Records:[]take_record, Cut:?route)<transacts>:string =
    var Line:string = "Places, everyone."
    if (Last := Records[Records.Length - 1]):
        set Line = "Take {Last.TakeNumber}. You went through {RouteName(Last.Route)}."
    if (C := Cut?):
        set Line = Line + " Cut: {RouteName(C)}."
    Line
