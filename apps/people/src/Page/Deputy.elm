module Page.Deputy exposing (Model, Msg, init, offered, update, view)

{-| "My deputy for approvals" in Settings: a person and a date range. While it holds, the
deputy is a second approver of the manager step of my team's requests, also of those that
already wait. The server
checks the person (they must lead a team or work in HR) and the dates; what it refuses
lands on the field.
-}

import Api exposing (Failure)
import Api.Calendar as Calendar exposing (Delegation)
import Api.Employee exposing (EmployeeOption)
import Context exposing (Context, Out(..))
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Text as Text
import Klar.Theme as Theme
import Ui
import Url.Builder


type alias Model =
    { deputies : Remote (List Delegation)
    , person : Select.State String
    , options : Remote (List (Select.Option String))
    , range : DateRangePicker.State
    , saving : Bool
    , errors : Dict String String
    , writes : Api.Writes
    }


type Msg
    = GotDeputies (Result Failure (List Delegation))
    | GotOptions String (Result Failure (List EmployeeOption))
    | PersonMsg (Select.Msg String)
    | RangeMsg DateRangePicker.Msg
    | Save
    | Saved (Result Failure Delegation)
    | End Int
    | Ended (Result Failure ())
    | NoOp


{-| Whether the person can have a deputy: only somebody who approves needs one.
-}
offered : Context -> Bool
offered ctx =
    ctx.can "leave.approve"


init : Context -> ( Model, Cmd Msg )
init ctx =
    ( { deputies = Remote.Loading
      , person = Select.init "deputy-person"
      , options = Remote.NotAsked
      , range = DateRangePicker.init "deputy-range"
      , saving = False
      , errors = Dict.empty
      , writes = Api.noWrites
      }
    , Cmd.batch [ loadDeputies ctx, searchOptions ctx "" ]
    )


loadDeputies : Context -> Cmd Msg
loadDeputies ctx =
    Api.get (Ui.lang ctx) "/api/delegations" Calendar.delegationsDecoder GotDeputies


searchOptions : Context -> String -> Cmd Msg
searchOptions ctx text =
    Api.get (Ui.lang ctx)
        (Url.Builder.absolute [ "api", "employee-options" ] [ Url.Builder.string "q" text ])
        Api.Employee.employeeOptionsDecoder
        (GotOptions text)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        GotDeputies result ->
            ( { model | deputies = Ui.settle model.deputies result }, Cmd.none, ended result )

        GotOptions text result ->
            if text == Select.query model.person then
                ( { model | options = Ui.settle model.options (Result.map (List.map (\o -> Select.option (String.fromInt o.id) (o.name ++ " · " ++ o.number))) result) }, Cmd.none, ended result )

            else
                ( model, Cmd.none, [] )

        PersonMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.person

                search =
                    if Select.query select /= Select.query model.person then
                        searchOptions ctx (Select.query select)

                    else
                        Cmd.none
            in
            ( { model | person = select, errors = Dict.remove "delegateId" model.errors }, Cmd.batch [ Cmd.map PersonMsg cmd, search ], [] )

        RangeMsg inner ->
            let
                ( range, cmd ) =
                    DateRangePicker.update inner model.range
            in
            ( { model | range = range, errors = Dict.remove "toDate" (Dict.remove "fromDate" model.errors) }, Cmd.map RangeMsg cmd, [] )

        Save ->
            case ( Select.value model.person |> Maybe.andThen String.toInt, DateRangePicker.value model.range ) of
                ( Just person, Just ( from, to ) ) ->
                    if model.saving then
                        ( model, Cmd.none, [] )

                    else
                        let
                            body =
                                E.object [ ( "delegateId", E.int person ), ( "fromDate", E.string (Date.toIso from) ), ( "toDate", E.string (Date.toIso to) ) ]

                            ( key, writes ) =
                                Api.keyFor ctx.keySeed "deputy" body model.writes
                        in
                        ( { model | saving = True, writes = writes, errors = Dict.empty }
                        , Api.send (Ui.lang ctx) "POST" "/api/delegations" key body Calendar.delegationDecoder Saved
                        , []
                        )

                _ ->
                    let
                        errors =
                            Dict.fromList
                                (( "delegateId", Ui.pick ctx "Velg hvem som handler for deg." "Choose who acts for you." )
                                    :: (if DateRangePicker.value model.range == Nothing then
                                            [ ( "toDate", Ui.pick ctx "Velg perioden." "Choose the period." ) ]

                                        else
                                            []
                                       )
                                    |> List.filter (\( field, _ ) -> field /= "delegateId" || Select.value model.person == Nothing)
                                )
                    in
                    ( { model | errors = errors }, toField errors, [] )

        Saved (Ok _) ->
            ( { model | saving = False, writes = Api.settleWrite (Ok ()) model.writes, person = Select.clear model.person, range = DateRangePicker.clear model.range, deputies = Remote.refresh model.deputies }
            , loadDeputies ctx
            , [ Notify Theme.Success (Ui.pick ctx "Stedfortrederen er lagret." "The deputy is saved.") ]
            )

        Saved (Err failure) ->
            ( { model | saving = False, writes = Api.settleWrite (Err failure) model.writes, errors = failure.fields }
            , toField failure.fields
            , if failure.status == 401 then
                [ SessionEnded ]

              else if Dict.isEmpty failure.fields then
                [ Notify Theme.Danger failure.message ]

              else
                []
            )

        End id ->
            let
                body =
                    E.null

                ( key, writes ) =
                    Api.keyFor ctx.keySeed ("deputy-end-" ++ String.fromInt id) body model.writes
            in
            ( { model | writes = writes }, Api.send (Ui.lang ctx) "DELETE" ("/api/delegations/" ++ String.fromInt id) key body (D.succeed ()) Ended, [] )

        Ended (Ok _) ->
            -- the row goes, and the button in it
            ( model
            , Cmd.batch [ loadDeputies ctx, Klar.focus "deputy-person" NoOp ]
            , [ Notify Theme.Success (Ui.pick ctx "Stedfortrederen er avsluttet." "The deputy is ended.") ]
            )

        Ended (Err failure) ->
            ( model, Cmd.none, [ Notify Theme.Danger failure.message ] )

        NoOp ->
            ( model, Cmd.none, [] )


toField : Dict String String -> Cmd Msg
toField =
    Ui.focusFirst NoOp [ ( "delegateId", "deputy-person" ), ( "fromDate", "deputy-range-from" ), ( "toDate", "deputy-range-from" ) ]


ended : Result Failure a -> List Out
ended result =
    if Ui.expired result then
        [ SessionEnded ]

    else
        []


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx

        error field =
            Dict.get field model.errors

        mine =
            Remote.toMaybe model.deputies |> Maybe.withDefault [] |> List.filter .mine
    in
    Card.view [ Card.title (t "Min stedfortreder for godkjenning" "My deputy for approvals") ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Text.muted (t "Mens perioden varer, kan stedfortrederen avgjøre søknadene fra teamet ditt sammen med deg, også dem som venter når den begynner." "While the period lasts, the deputy can decide your team's requests as well as you, also those that wait when it begins.")
            , Select.view PersonMsg
                [ Select.label (t "Stedfortreder" "Deputy")
                , Select.remote model.options
                , Select.serverSearch
                , Select.searchPlaceholder (t "Søk etter navn eller nummer" "Search by name or number")
                , Select.errorMaybe (error "delegateId")
                , Select.settings ctx.settings
                ]
                model.person
            , DateRangePicker.view RangeMsg
                [ DateRangePicker.label (t "Periode" "Period")
                , DateRangePicker.errorMaybe (Maybe.map Just (error "toDate") |> Maybe.withDefault (error "fromDate"))
                , DateRangePicker.settings ctx.settings
                ]
                model.range
            , Layout.row [ Layout.gap 3 ]
                [ Button.view [ Button.primary, Button.id "deputy-save", Button.icon Icon.check, Button.loading model.saving, Button.onClick Save, Button.settings ctx.settings ] (t "Lagre stedfortreder" "Save deputy") ]
            , if List.isEmpty mine then
                Text.muted (t "Du har ingen stedfortreder." "You have no deputy.")

              else
                Layout.stack [ Layout.gap 2 ] (List.map (row ctx) mine)
            ]
        ]


row : Context -> Delegation -> Html Msg
row ctx d =
    Layout.row [ Layout.gap 3, Layout.alignCenter ]
        [ Alert.view [ Alert.tone (toneOf d), Alert.compact, Alert.id ("deputy-" ++ String.fromInt d.id), Alert.settings ctx.settings ]
            (d.delegateName
                ++ ": "
                ++ Ui.day ctx d.fromDate
                ++ " - "
                ++ Ui.day ctx d.toDate
                ++ (if d.active then
                        Ui.pick ctx " (gjelder nå)" " (active now)"

                    else
                        ""
                   )
            )
        , Layout.spacer
        , Button.view [ Button.secondary, Button.small, Button.id ("deputy-end-" ++ String.fromInt d.id), Button.onClick (End d.id), Button.settings ctx.settings ] (Ui.pick ctx "Avslutt" "End")
        ]


toneOf : Delegation -> Theme.Tone
toneOf d =
    if d.active then
        Theme.Success

    else
        Theme.Info
