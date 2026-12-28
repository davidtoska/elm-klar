module Page.Deputy exposing (Model, Msg, init, offered, update, view)

{-| "My deputy for approvals" in Settings: a person and a date range. While it holds, the
deputy is a second approver of the manager step of my team's requests, also of those that
already wait. The server
checks the person (they must lead a team or work in HR) and the dates; what it refuses
lands on the field.
-}

import Api
import Api.Calendar as Calendar exposing (Delegation)
import Api.Employee exposing (EmployeeOption)
import Context exposing (Context, Out(..))
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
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


{-| `saveKeys` are the keys of the form. They are new when a deputy that was on the list is gone from it
(`deputiesRead`): the same person and period is then a new wish, and no longer the save that got no answer.
`keys` are the ones of the other writes, and what those are taken from.
-}
type alias Model =
    { deputies : Remote (List Delegation)
    , person : Select.State String
    , options : Remote (List (Select.Option String))
    , range : DateRangePicker.State
    , saving : Bool
    , errors : Dict String String
    , keys : KlarApi.Keys
    , saveKeys : KlarApi.Keys
    }


type Msg
    = GotDeputies (Result Remote.Problem (List Delegation))
    | GotOptions String (Result Remote.Problem (List EmployeeOption))
    | PersonMsg (Select.Msg String)
    | RangeMsg DateRangePicker.Msg
    | Save
    | Saved (KlarApi.Reply Delegation)
    | End Int
    | Ended (KlarApi.Reply ())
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
      , keys = Context.keys ctx "deputy"
      , saveKeys = Context.keys ctx "deputy-new"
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
            ( deputiesRead result model, Cmd.none, ended result )

        GotOptions text result ->
            if text == Select.query model.person then
                ( { model | options = Remote.settle model.options (Result.map (List.map (\o -> Select.option (String.fromInt o.id) (o.name ++ " · " ++ o.number))) result) }, Cmd.none, ended result )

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

                            ( saveKeys, cmd ) =
                                Api.write (Ui.lang ctx)
                                    { method = "POST", url = "/api/delegations", body = Just body }
                                    Calendar.delegationDecoder
                                    Saved
                                    model.saveKeys
                        in
                        ( { model | saving = True, saveKeys = saveKeys, errors = Dict.empty }, cmd, [] )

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

        Saved reply ->
            case KlarApi.settle reply model.saveKeys of
                ( saveKeys, Ok _ ) ->
                    ( { model | saving = False, saveKeys = saveKeys, person = Select.clear model.person, range = DateRangePicker.clear model.range, deputies = Remote.refresh model.deputies }
                    , loadDeputies ctx
                    , [ Notify Theme.Success (Ui.pick ctx "Stedfortrederen er lagret." "The deputy is saved.") ]
                    )

                ( saveKeys, Err problem ) ->
                    let
                        fields =
                            KlarApi.fields problem
                    in
                    ( { model | saving = False, saveKeys = saveKeys, errors = fields }
                    , if KlarApi.sessionEnded problem || not (Dict.isEmpty fields) then
                        toField fields

                      else
                        -- it may be saved all the same
                        loadDeputies ctx
                    , if KlarApi.sessionEnded problem then
                        [ SessionEnded ]

                      else if Dict.isEmpty fields then
                        [ Notify Theme.Danger (Ui.explain (Ui.lang ctx) problem) ]

                      else
                        []
                    )

        End id ->
            let
                -- one that is ended never comes back; a new one has another id
                ( keys, cmd ) =
                    Api.write (Ui.lang ctx)
                        { method = "DELETE", url = "/api/delegations/" ++ String.fromInt id, body = Nothing }
                        (D.succeed ())
                        Ended
                        model.keys
            in
            ( { model | keys = keys }, cmd, [] )

        Ended reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok _ ) ->
                    -- the row goes, and the button in it
                    ( { model | keys = keys }
                    , Cmd.batch [ loadDeputies ctx, Klar.focus "deputy-person" NoOp ]
                    , [ Notify Theme.Success (Ui.pick ctx "Stedfortrederen er avsluttet." "The deputy is ended.") ]
                    )

                ( keys, Err problem ) ->
                    ( { model | keys = keys }
                    , if KlarApi.sessionEnded problem then
                        Cmd.none

                      else
                        -- it may be ended all the same
                        loadDeputies ctx
                    , if KlarApi.sessionEnded problem then
                        [ SessionEnded ]

                      else
                        [ Notify Theme.Danger (Ui.explain (Ui.lang ctx) problem) ]
                    )

        NoOp ->
            ( model, Cmd.none, [] )


deputiesRead : Result Remote.Problem (List Delegation) -> Model -> Model
deputiesRead result model =
    let
        ids =
            Remote.toMaybe >> Maybe.withDefault [] >> List.map .id

        settled =
            { model | deputies = Remote.settle model.deputies result }

        gone id =
            not (List.member id (ids settled.deputies))
    in
    if List.any gone (ids model.deputies) then
        let
            ( keys, saveKeys ) =
                KlarApi.newKeys model.keys
        in
        { settled | keys = keys, saveKeys = saveKeys }

    else
        settled


toField : Dict String String -> Cmd Msg
toField =
    Ui.focusFirst NoOp [ ( "delegateId", "deputy-person" ), ( "fromDate", "deputy-range-from" ), ( "toDate", "deputy-range-from" ) ]


ended : Result Remote.Problem a -> List Out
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
