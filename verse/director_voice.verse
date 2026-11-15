# director_voice: the only place the game talks to the model.
# The model does two things (decision D4): write the Director's notes, and
# answer one typed question, "do you believe the actor?". Verse picks the
# edit. Every call has a timeout and a template fallback (decision D5), so a
# missing persona, a timeout, a throttle or a moderation block still plays
# a full game.

using { /Verse.org/Simulation }
using { /Verse.org/SceneGraph }
using { /Fortnite.com/Devices }
using { /UnrealEngine.com/Conversations }
using { /UnrealEngine.com/Temporary/Diagnostics }
using { /Verse.org/Chat }
using { /Verse.org/AgentGroup }

VoiceText<localizes>(S:string):message = "{S}"

# Persona rules (HACKATHON_RESEARCH section 7): demanding and theatrical,
# never cruel, clean language, no romantic, medical or mental-health talk,
# only claims what the game told it, English only.
DirectorPersonality<localizes>:message = "You are THE DIRECTOR, a legendary, washed-up, theatrical film director shooting the last night of your final film, THE FINAL CUT, on a studio backlot with three sets: the saloon (a Wild West scene), the starship (sci-fi) and the haunted house (horror). The player is your stunt double, who must nail five stunts tonight or be cut from the film forever, and who keeps going off-script. You study every habit and every broken promise. You speak in short, punchy lines like a director on set: confident, dramatic, witty, never cruel. Use clean language only. Never talk about romance, health, medicine or feelings of distress. Only state facts you are given about the takes; never invent events. Always answer in English. Keep every reply under 25 words."

# Typed answers from the model. Field names guide what it writes.
director_line := struct:
    # What the Director says, one or two short sentences.
    Line:message

director_verdict := struct:
    # True to believe the actor's promise, false to doubt it.
    BelieveActor:logic

# The three sets, as the model names them when the actor makes a promise.
promised_set := enum{Saloon, Starship, HauntedHouse}

# Emitted by the model when the actor says out loud which set they will
# run next ("I'm taking the starship").
director_promise := struct:
    # The set the stunt double promised to use on the next take.
    PromisedSet:promised_set

PromiseActionName<localizes>:message = "record_stunt_promise"
PromiseActionInfo<localizes>:message = "Call this ONLY when the stunt double clearly tells you which set they will use on their next take: the saloon, the starship or the haunted house. Do not call it for anything else."

# Voice-chat membership for the set's channel. Everyone may speak.
director_voice_member := class(has_voice_member_info):
    var CanBroadcast<override>:logic = true

DirectorChannelName<localizes>:message = "The Set"

director_voice := class:
    var MaybePersona:?persona_component = false
    # The set's voice channel: the Director speaks into it and the
    # stunt double hears it. False when the channel could not be made.
    Crew:agent_group(director_voice_member) = agent_group(director_voice_member){}
    var MaybeChannel:?voice_channel(director_voice_member) = false
    # How long to wait for the model before using the fallback.
    TimeoutSeconds:float = 7.0
    # Fires when the actor promises a set by voice (the model's action).
    PromiseEvent:event(route) = event(route){}
    # True only during the PROMISE phase; promises outside it are ignored,
    # so the model can't invent one while it is shouting other lines.
    var Listening:logic = false

    OnPromise(P:director_promise):void =
        R := case (P.PromisedSet):
            promised_set.Saloon => route.A
            promised_set.Starship => route.B
            promised_set.HauntedHouse => route.C
        if (Listening?):
            Print("Voice promise heard: {RouteName(R)}")
            PromiseEvent.Signal(R)
        else:
            Print("Ignored a promise outside the promise window.")

    # Finds the Director's persona in the scene. Without one, every call
    # below uses its fallback.
    Bind(Device:creative_device):void =
        if (Sim := Device.GetSimulationEntity[]):
            for (Persona : Sim.FindDescendantComponents(persona_component)):
                if (not MaybePersona?):
                    set MaybePersona = option{Persona}
        if (Persona := MaybePersona?):
            if (Persona.SetPersonality[DirectorPersonality]):
                Print("Director persona bound.")
            else:
                Print("Director persona found; personality not set.")
        else:
            Print("No Director persona in the scene; using template lines.")
        if (Sim := Device.GetSimulationEntity[]):
            Channel := voice_channel(director_voice_member):
                Name := DirectorChannelName
                Group := Crew
            Added := Sim.AddChatChannel(Channel)
            if (Added.GetSuccess[]):
                Channel.Enable()
                set MaybeChannel = option{Channel}
                Print("Director voice channel ready.")
            else:
                Print("Director voice channel could not be added; HUD only.")
        if (Persona := MaybePersona?):
            if (Persona.SetVoice[brute_gunner_voice{}]):
                Print("Director voice set.")
            # The voice parley: the model turns "I'll run the starship" into
            # a promise the game can act on.
            Binding := prompt_binding_definition:
                Name := PromiseActionName
                Description := PromiseActionInfo
            Persona.GetAISession().RegisterAction(Binding, false, director_promise, OnPromise)
            Print("Voice promise action registered.")

    # Puts the stunt double on set: they join the channel and can talk
    # to the Director with the conversation hotkey.
    JoinSet(Actor:agent):void =
        if (Channel := MaybeChannel?):
            if (Crew.AddMember(Actor, director_voice_member{}).GetSuccess[]):
                Print("Actor joined the set channel.")
            if (Persona := MaybePersona?, Player := player[Actor]):
                Player.SetConversationTarget(Persona, Channel)

    # The Director says a line out loud. The HUD shows the same moment,
    # so a failure here only costs the sound.
    Shout(Instructions:string):void =
        spawn{ShoutWithRetry("{Instructions} Only speak the line; do not call any action or tool.")}

    # The persona refuses a line while it is still busy, so a shout that
    # lands on top of another one waits and tries again (up to 3 times).
    ShoutWithRetry(Instructions:string)<suspends>:void =
        var Tries:int = 0
        loop:
            Spoke := Say(Instructions)
            if (Spoke?):
                break
            set Tries += 1
            if (Tries >= 3):
                break
            Sleep(1.2)

    # True when the persona accepted the line and will speak it (with
    # Fortnite's own subtitles).
    Say(Instructions:string):logic =
        if (Persona := MaybePersona?, Channel := MaybeChannel?):
            Line := VoiceText(Instructions)
            if (Persona.PromptToTalk[Line, persona_interruption_rule.InterruptOnPromptStart, Channel]):
                Print("Director speaking.")
                return true
            Print("Director could not speak (not in channel or busy).")
        false

    HasPersona()<transacts><decides>:void =
        MaybePersona?

    # The Director speaks its notes on the take out loud and waits until it
    # finishes (at most MaxSeconds). False when it could not speak, so the
    # caller shows Notes on the HUD instead.
    SpeakNotes(Memory:string, LastTake:string, MaxSeconds:float)<suspends>:logic =
        Ask := "Here is everything that happened on set so far:\n{Memory}\nThe take that just ended: {LastTake}\nSay your notes to the actor on that take in one or two short sentences, then demand to know which set they will use next. Under 30 words."
        # Let the "CUT!" line finish first; a second prompt while the
        # persona is talking is refused.
        if (Persona := MaybePersona?):
            race:
                Persona.StopSayEvent.Await()
                Sleep(4.0)
        SayOrRetry(Ask, MaxSeconds)

    # The Director's spoken closing line on the end card.
    SpeakClosing(Memory:string, Verdict:string, MaxSeconds:float)<suspends>:logic =
        Ask := "The film is wrapped. Everything that happened:\n{Memory}\nThe final verdict: {Verdict}. Say one closing note to the actor on their performance as a stunt double, in one or two sentences, under 30 words."
        if (Persona := MaybePersona?):
            race:
                Persona.StopSayEvent.Await()
                Sleep(4.0)
        SayOrRetry(Ask, MaxSeconds)

    # Says a line and waits for it to finish (at most MaxSeconds). If the
    # persona is still busy, tries once more after a short pause.
    SayOrRetry(Ask:string, MaxSeconds:float)<suspends>:logic =
        var Accepted:logic = Say(Ask)
        if (not Accepted?):
            Sleep(1.5)
            set Accepted = Say(Ask)
        if (Persona := MaybePersona?, Accepted?):
            race:
                Persona.StopSayEvent.Await()
                Sleep(MaxSeconds)
            return true
        false

    # The Director's notes after a take, as a ready-to-show message.
    # Fallback is the template line.
    Notes(Memory:string, LastTake:string, Fallback:message)<suspends>:message =
        Ask := "Here is everything that happened on set so far:\n{Memory}\nThe take that just ended: {LastTake}\nGive the actor your notes on that take in one or two short sentences, then demand to know which set they will use next."
        Reply := AskLine(Ask)
        if (Answer := Reply?):
            Answer
        else:
            Fallback

    # Whether the Director believes the actor's claim for the next take.
    # Fallback is the rule-based answer from director_core.
    Believe(Memory:string, ClaimText:string, Promises:int, Broken:int, Fallback:logic)<suspends>:logic =
        Ask := "Here is everything that happened on set so far:\n{Memory}\nTheir record: {Promises} promises made before this one, {Broken} broken.\nThe actor now says: next take I will use {ClaimText}. Judge only by that record. A clean record earns trust; a habit of broken promises earns doubt. Do you believe them? Set BelieveActor to true to believe or false to doubt."
        Reply := AskVerdict(Ask)
        if (Answer := Reply?):
            Answer
        else:
            Fallback

    # The Director's closing line on the end card.
    ClosingNote(Memory:string, Verdict:string, Fallback:message)<suspends>:message =
        Ask := "The film is wrapped. Everything that happened:\n{Memory}\nThe final verdict: {Verdict}. Give the actor one closing note on their performance as a stunt double, in one sentence."
        Reply := AskLine(Ask)
        if (Answer := Reply?):
            Answer
        else:
            Fallback

    # The model's answer must be a struct (Prompt rejects a bare string or
    # logic at runtime with "Disallowed type"), and text comes back as a
    # message, which the HUD shows directly.
    AskLine(Ask:string)<suspends>:?message =
        if (Persona := MaybePersona?):
            Session := Persona.GetAISession()
            Session.ClearHistory()
            Instructions := VoiceText(Ask)
            Answer:?message = race:
                block:
                    Result := Session.Prompt(Instructions, director_line)
                    if (Reply := Result.GetSuccess[]):
                        option{Reply.Line}
                    else:
                        Print("Director line prompt failed; using fallback.")
                        false
                block:
                    Sleep(TimeoutSeconds)
                    Print("Director line prompt timed out; using fallback.")
                    false
            return Answer
        false

    AskVerdict(Ask:string)<suspends>:?logic =
        if (Persona := MaybePersona?):
            Session := Persona.GetAISession()
            Session.ClearHistory()
            Instructions := VoiceText(Ask)
            Answer:?logic = race:
                block:
                    Result := Session.Prompt(Instructions, director_verdict)
                    if (Reply := Result.GetSuccess[]):
                        option{Reply.BelieveActor}
                    else:
                        Print("Director believe prompt failed; using fallback.")
                        false
                block:
                    Sleep(TimeoutSeconds)
                    Print("Director believe prompt timed out; using fallback.")
                    false
            return Answer
        false
