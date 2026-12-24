module Page.AdmissionsBoard exposing (applyMove, columns, needsMore, refusal, view)

{-| The board of admissions as `Klar.Kanban` draws it, and the pure half of its moves: the columns of a
board, a move applied to the board, why a move is refused before it is sent, and which moves need more
fields first. `Page.Admissions` keeps the state and sends the writes.
-}

import Api.Admissions as Data exposing (Application, Board)
import Context exposing (Context)
import Copy.Admissions as Copy
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Date as Date
import Klar.Ids as Ids exposing (Ids)
import Klar.Kanban as Kanban
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme
import Timetable
import Ui


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


columns : Locale -> Board -> List (Kanban.Column String Application)
columns locale board =
    List.map
        (\stage ->
            Kanban.column stage.stage (Copy.stageName locale stage.stage) stage.cards
                |> Kanban.withTotalCount stage.total
                |> (case ( stage.stage, Kanban.limit board.interviewLimit ) of
                        ( "interview", Just limit ) ->
                            Kanban.withLimit limit

                        _ ->
                            identity
                   )
        )
        board.stages


{-| The board after a move: the card in its new stage, the totals and the places taken with it.
-}
applyMove : Locale -> Kanban.Move Int String -> Board -> Result Kanban.Problem Board
applyMove locale change board =
    let
        by =
            \stage n ->
                if Kanban.source change == Kanban.target change then
                    n

                else if stage == Kanban.source change then
                    n - 1

                else if stage == Kanban.target change then
                    n + 1

                else
                    n

        step stage =
            if Data.placed stage then
                1

            else
                0
    in
    columns locale board
        |> Kanban.applyMove Ids.int Ids.string .id change
        |> Result.map
            (\moved ->
                { board
                    | taken = board.taken + step (Kanban.target change) - step (Kanban.source change)
                    , stages =
                        List.map2
                            (\stage column -> { stage | cards = List.map (\a -> { a | stage = stage.stage }) (Kanban.cards column), total = by stage.stage stage.total })
                            board.stages
                            moved
                }
            )


find : Int -> Board -> Maybe Application
find id board =
    board.stages |> List.concatMap .cards |> List.filter (\a -> a.id == id) |> List.head


{-| The rule of the board: a stage that does not follow, and a decision the role may not make.
-}
refusal : Context -> Kanban.Move Int String -> Maybe String
refusal context change =
    let
        from =
            Kanban.source change

        to =
            Kanban.target change

        words =
            Copy.longText (Settings.locale context.settings)
    in
    if from == to then
        Nothing

    else if not (Data.legal from to) then
        Just (words.illegal from to)

    else if (to == "offered" || to == "declined" || from == "declined") && not (Context.can context "admissions.decide") then
        Just words.decide

    else
        Nothing


{-| A move the server would refuse for a missing field: the drawer asks for it first.
-}
needsMore : Kanban.Move Int String -> Board -> Maybe Application
needsMore change board =
    find (Kanban.cardId change) board
        |> Maybe.andThen
            (\a ->
                let
                    asks =
                        case Kanban.target change of
                            "applied" ->
                                not (Data.hasContact a)

                            "reviewing" ->
                                a.documents < 5

                            "interview" ->
                                True

                            "offered" ->
                                True

                            _ ->
                                False
                in
                if asks && Kanban.source change /= Kanban.target change then
                    Just a

                else
                    Nothing
            )


view :
    { toMsg : Kanban.Msg -> msg, onOpen : Int -> msg, onRetry : msg, onRetrySave : msg, saving : Int -> Remote () }
    -> Context
    -> Remote Board
    -> Kanban.State
    -> Html msg
view on context board state =
    let
        locale =
            Settings.locale context.settings
    in
    Kanban.view on.toMsg
        [ Kanban.onOpen on.onOpen
        , Kanban.onRetry on.onRetry
        , Kanban.onRetrySave (\_ -> on.onRetrySave)
        , Kanban.saves on.saving
        , Kanban.disabled (not (Context.can context "admissions.write"))
        , Kanban.validateMove Ids.string (refusal context)
        , Kanban.headingLevel 2
        , Kanban.settings context.settings
        ]
        { label = text locale "Søknader etter steg" "Applications by stage"
        , columns = Remote.map (columns locale) board
        , columnIds = Ids.string
        , cardIds = Ids.int
        , cardId = .id
        , title = Data.name
        , content = card context.settings
        }
        state


card : Settings -> Application -> Html msg
card settings a =
    let
        locale =
            Settings.locale settings

        badge tone words =
            Badge.view [ Badge.tone tone, Badge.settings settings ] words

        live =
            not (List.member a.stage [ "enrolled", "declined", "withdrawn" ])

        days =
            String.fromInt a.daysInStage ++ text locale " d i steget" " d in stage"

        offer =
            case ( a.stage == "offered", Maybe.andThen Date.fromIso a.offerExpiresOn, Settings.today settings ) of
                ( True, Just expires, Just today ) ->
                    let
                        left =
                            Date.diffDays today expires
                    in
                    if left < 0 then
                        [ badge Theme.Danger (text locale "Tilbudet er utløpt" "Offer has run out") ]

                    else if left == 0 then
                        [ badge Theme.Warning (text locale "Svarfrist i dag" "Answer due today") ]

                    else
                        [ badge
                            (if left <= 3 then
                                Theme.Warning

                             else
                                Theme.Neutral
                            )
                            (text locale ("Svarfrist om " ++ String.fromInt left ++ " d") ("Offer expires in " ++ String.fromInt left ++ " d"))
                        ]

                _ ->
                    []
    in
    Layout.stack [ Layout.gap 1 ]
        [ if a.currentSchool == "" then
            Html.text ""

          else
            Text.muted a.currentSchool
        , Text.caption
            ((case a.score of
                Just score ->
                    text locale "Poeng " "Score " ++ String.fromInt score ++ " · "

                Nothing ->
                    ""
             )
                ++ String.fromInt a.documents
                ++ text locale " av 5 dokumenter" " of 5 documents"
            )
        , case ( a.stage == "interview", a.interviewAt ) of
            ( True, Just at ) ->
                Text.caption (interview settings at)

            _ ->
                Html.text ""
        , Layout.row [ Layout.gap 1, Layout.wrap ]
            ((if live && a.stage /= "offered" then
                [ badge
                    (if a.daysInStage > 14 then
                        Theme.Warning

                     else
                        Theme.Neutral
                    )
                    days
                ]

              else
                []
             )
                ++ offer
                ++ (if a.siblingOf /= Nothing then
                        [ badge Theme.Info (Copy.sourceName locale "sibling") ]

                    else
                        []
                   )
            )
        ]


interview : Settings -> String -> String
interview settings at =
    let
        minutes =
            Maybe.map2 (\h m -> h * 60 + m) (String.toInt (String.slice 11 13 at)) (String.toInt (String.slice 14 16 at))
    in
    Ui.date settings (String.left 10 at) ++ (minutes |> Maybe.map (\m -> " " ++ Timetable.clock m) |> Maybe.withDefault "")
