module Palette exposing (Action(..), Config, Model, Msg, init, open, update, view)

{-| The command palette (Ctrl+K, the search field of the top bar): the pages the person may
open, what can be done from anywhere, a jump to a date or a week, the choices of the display,
another demo user, and the events, people and rooms the server finds.

What an item does is an `Action`; the shell carries it out.

-}

import Api exposing (Failure, User)
import Api.Search as Search exposing (Hits)
import Context exposing (Context)
import Copy.Search as Copy
import Jump
import Klar.CommandPalette as CommandPalette
import Klar.Date exposing (Date)
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Icon.Calendar as CalendarIcon
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.Theme as Theme
import Navigation
import Page.Search as SearchPage
import Route exposing (Mode(..))
import When


type Action
    = Visit String
    | OpenAway
    | Display Settings
    | SwitchUser User


type alias Model =
    { palette : CommandPalette.State
    , hits : Remote Hits
    }


type Msg
    = PaletteMsg CommandPalette.Msg
    | Got String (Result Failure Hits)
    | Pick Action
    | Ask String
    | Retry


{-| What the items need besides the page context: the view and the day the calendar stands on, and
the people a demo may switch to.
-}
type alias Config =
    { mode : Mode
    , shown : Date
    , demoUsers : List User
    }


init : Model
init =
    { palette = CommandPalette.init "palette", hits = Remote.NotAsked }


open : String -> Model -> ( Model, Cmd Msg )
open opener model =
    CommandPalette.open opener model.palette
        |> Tuple.mapBoth (\palette -> { model | palette = palette, hits = Remote.NotAsked }) (Cmd.map PaletteMsg)


update : Msg -> Model -> ( Model, Cmd Msg, Maybe Action )
update msg model =
    case msg of
        PaletteMsg inner ->
            let
                ( palette, cmd ) =
                    CommandPalette.update inner model.palette

                next =
                    { model | palette = palette }
            in
            if CommandPalette.query palette == CommandPalette.query model.palette then
                ( next, Cmd.map PaletteMsg cmd, Nothing )

            else
                ask next (Cmd.map PaletteMsg cmd)

        Got text result ->
            if text == CommandPalette.query model.palette then
                ( { model | hits = Remote.settle model.hits (Result.mapError Api.toProblem result) }, Cmd.none, Nothing )

            else
                ( model, Cmd.none, Nothing )

        Pick action ->
            ( model, Cmd.none, Just action )

        Ask words ->
            -- A command without its argument: the palette opens again with the words written.
            CommandPalette.open "" model.palette
                |> Tuple.mapBoth (\palette -> { model | palette = CommandPalette.setQuery (words ++ " ") palette, hits = Remote.NotAsked }) (Cmd.map PaletteMsg)
                |> (\( next, cmd ) -> ( next, cmd, Nothing ))

        Retry ->
            ask model Cmd.none


{-| Asks the server for the text, unless it is too short or a command.
-}
ask : Model -> Cmd Msg -> ( Model, Cmd Msg, Maybe Action )
ask model cmd =
    let
        text =
            CommandPalette.query model.palette
    in
    if String.length text < Search.minimum || isJump text then
        ( { model | hits = Remote.NotAsked }, cmd, Nothing )

    else
        ( { model | hits = Remote.Loading }, Cmd.batch [ cmd, Search.fetch text (Got text) ], Nothing )


jumpWords : { date : List String, week : List String }
jumpWords =
    { date = [ "date", "dato" ], week = [ "week", "uke" ] }


isJump : String -> Bool
isJump text =
    List.any (\word -> String.startsWith (word ++ " ") (String.toLower text)) (jumpWords.date ++ jumpWords.week)



-- VIEW


view : Context -> Config -> Model -> Overlay.Overlay Msg
view ctx config model =
    let
        l =
            Context.locale ctx

        text =
            CommandPalette.query model.palette
    in
    CommandPalette.view PaletteMsg
        [ CommandPalette.sections
            (results ctx text model.hits
                ++ [ CommandPalette.section (Copy.goTo l) (places ctx)
                   , CommandPalette.section (Copy.actions l) (actions ctx config model)
                   , CommandPalette.section (Copy.calendarView l) (views l config)
                   , CommandPalette.section (Copy.display l) (display l ctx.settings)
                   , CommandPalette.section (Copy.demoUsers l) (demoUsers l ctx config)
                   ]
            )
        , CommandPalette.ariaLabel (Copy.paletteHint l)
        , CommandPalette.placeholder (Copy.paletteHint l)
        , CommandPalette.settings ctx.settings
        ]
        model.palette


visit : String -> String -> CommandPalette.Item Msg
visit label address =
    CommandPalette.item label (Pick (Visit address))


results : Context -> String -> Remote Hits -> List (CommandPalette.Section Msg)
results ctx text hits =
    let
        l =
            Context.locale ctx

        one title =
            CommandPalette.remote title (Remote.map (\_ -> []) hits)
                |> CommandPalette.onRetry Retry
                |> CommandPalette.withEmptyText (Copy.emptyTitle l)

        group title items =
            if List.isEmpty items then
                []

            else
                [ CommandPalette.remote title (Remote.Loaded items) ]

        found =
            Remote.toMaybe hits |> Maybe.withDefault { events = [], people = [], rooms = [] }
    in
    if text == "" then
        []

    else if Search.isEmpty found then
        [ one (Copy.title l) ]

    else
        group (Copy.events l)
            (List.map
                (\event ->
                    visit event.title (SearchPage.eventAddress event)
                        |> CommandPalette.withDescription (When.range ctx event)
                        |> CommandPalette.withId ("event-" ++ event.calendarId ++ "-" ++ event.eventId)
                        |> CommandPalette.withIcon Icon.calendar
                )
                found.events
            )
            ++ group (Copy.people l)
                (List.map
                    (\person ->
                        visit person.name (SearchPage.personAddress person.email)
                            |> CommandPalette.withDescription (String.join " · " (List.filter ((/=) "") [ person.title, person.email ]))
                            |> CommandPalette.withId ("person-" ++ person.email)
                            |> CommandPalette.withIcon Icon.user
                    )
                    found.people
                )
            ++ group (Copy.rooms l)
                (List.map
                    (\room ->
                        visit room.name (SearchPage.roomAddress ctx room.siteId)
                            |> CommandPalette.withDescription (Copy.roomFacts l room.site room.floor room.capacity)
                            |> CommandPalette.withId ("room-" ++ room.id)
                            |> CommandPalette.withIcon Icon.building
                    )
                    found.rooms
                )
            ++ [ CommandPalette.section (Copy.title l) [ visit (Copy.allResults l text) (SearchPage.address text) |> CommandPalette.withIcon Icon.search ] ]


places : Context -> List (CommandPalette.Item Msg)
places ctx =
    Navigation.places { permissions = ctx.permissions, locale = Context.locale ctx }
        |> List.map
            (\place ->
                visit place.label place.href
                    |> CommandPalette.withIcon place.icon
                    |> (Maybe.map (\char -> CommandPalette.withShortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char char ])) place.key
                            |> Maybe.withDefault identity
                       )
            )


actions : Context -> Config -> Model -> List (CommandPalette.Item Msg)
actions ctx config model =
    let
        l =
            Context.locale ctx

        mayWrite =
            List.member "calendar.write" ctx.permissions

        writing =
            if mayWrite then
                [ visit (Copy.createEvent l) "#/event/new"
                    |> CommandPalette.withIcon Icon.plus
                    |> CommandPalette.withKeywords [ "new", "meeting", "add", "ny", "møte" ]
                , visit (Copy.findTime l) "#/event/new/find" |> CommandPalette.withIcon Icon.users
                , CommandPalette.item (Copy.outOfOffice l) (Pick OpenAway)
                    |> CommandPalette.withIcon CalendarIcon.calendarX
                    |> CommandPalette.withKeywords [ "away", "holiday", "vacation", "ferie" ]
                ]

            else
                []
    in
    writing ++ [ dateItem l ctx config model, weekItem l ctx model ]


{-| The words after the command, as far as the palette has read them.
-}
argumentOf : List String -> Model -> String
argumentOf words model =
    CommandPalette.argument [ commands words (CommandPalette.item "" Retry) ] model.palette


commands : List String -> CommandPalette.Item msg -> CommandPalette.Item msg
commands words item =
    List.foldl CommandPalette.withCommand item words


dateItem : Locale -> Context -> Config -> Model -> CommandPalette.Item Msg
dateItem l ctx config model =
    (case Jump.toDate ctx.today (argumentOf jumpWords.date model) of
        Just date ->
            visit (Copy.goToDateOf l (Format.dateLong l date)) (Route.href (Route.Dated config.mode date))

        Nothing ->
            CommandPalette.item (Copy.goToDate l) (Ask (Locale.pick l { en = "date", nb = "dato" }))
                |> CommandPalette.withDescription (Copy.goToDateHelp l)
    )
        |> commands jumpWords.date
        |> CommandPalette.withId "go-to-date"
        |> CommandPalette.withIcon Icon.calendar


weekItem : Locale -> Context -> Model -> CommandPalette.Item Msg
weekItem l ctx model =
    (case Jump.toWeek ctx.today (argumentOf jumpWords.week model) of
        Just found ->
            visit (Copy.goToWeekOf l found.week found.year) (Route.href (Route.Dated WeekMode found.monday))

        Nothing ->
            CommandPalette.item (Copy.goToWeek l) (Ask (Locale.pick l { en = "week", nb = "uke" }))
                |> CommandPalette.withDescription (Copy.goToWeekHelp l)
    )
        |> commands jumpWords.week
        |> CommandPalette.withId "go-to-week"
        |> CommandPalette.withIcon Icon.calendar


views : Locale -> Config -> List (CommandPalette.Item Msg)
views l config =
    let
        item ( mode, label, char ) =
            visit label (Route.href (Route.Dated mode config.shown))
                |> CommandPalette.withShortcut (Shortcut.char char)
    in
    List.map item
        [ ( DayMode, Copy.day l, 'd' )
        , ( WorkWeekMode, Copy.workWeek l, 'x' )
        , ( WeekMode, Copy.week l, 'w' )
        , ( MonthMode, Copy.month l, 'm' )
        , ( AgendaMode, Copy.agenda l, 'a' )
        ]


{-| Language, mode and density. The words of both languages find them, so a person who cannot read
the language on screen can still change it.
-}
display : Locale -> Settings -> List (CommandPalette.Item Msg)
display l settings =
    let
        item group label words changed =
            CommandPalette.item label (Pick (Display changed))
                |> CommandPalette.withDescription group
                |> CommandPalette.withKeywords words
    in
    [ item (Copy.language l) "English" [ "language", "engelsk", "språk" ] (Settings.withLocale Locale.en settings)
    , item (Copy.language l) "Norsk bokmål" [ "norwegian", "language", "språk" ] (Settings.withLocale Locale.nb settings)
    , item (Copy.mode l) (Copy.light l) [ "light mode", "lys" ] (Settings.withMode Theme.Light settings)
    , item (Copy.mode l) (Copy.dark l) [ "dark mode", "mørk", "night" ] (Settings.withMode Theme.Dark settings)
    , item (Copy.mode l) (Copy.system l) [ "system mode" ] (Settings.withMode Theme.System settings)
    , item (Copy.density l) (Copy.compact l) [ "dense", "tett" ] (Settings.withDensity Theme.Compact settings)
    , item (Copy.density l) (Copy.normal l) [ "standard" ] (Settings.withDensity Theme.Normal settings)
    , item (Copy.density l) (Copy.comfortable l) [ "roomy", "luftig" ] (Settings.withDensity Theme.Comfortable settings)
    ]


demoUsers : Locale -> Context -> Config -> List (CommandPalette.Item Msg)
demoUsers l ctx config =
    config.demoUsers
        |> List.filter (\user -> user.email /= ctx.user.email)
        |> List.map
            (\user ->
                CommandPalette.item user.name (Pick (SwitchUser user))
                    |> CommandPalette.withDescription (Copy.demoUsers l)
                    |> CommandPalette.withIcon Icon.user
                    |> CommandPalette.withId ("demo-" ++ user.email)
            )
