module Page.Revisions exposing (Entry, Model, Msg, init, load, update, view)

{-| The Revisions tab of the quotation workspace (H14): the stored revisions with who wrote each
and when, and for the chosen one the fields that changed since the revision before it, as a
`Diff.fields`. The server lists them at `P/quotations/{id}/revisions` and gives one snapshot
at `.../revisions/{n}`.
-}

import Api exposing (Failure)
import Api.Records exposing (Record)
import Context exposing (Context)
import Copy
import Copy.Approval as A
import Copy.Status as Status
import Date.Text
import Dict
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Button as Button
import Klar.Date as Date
import Klar.Diff as Diff
import Klar.EmptyState as EmptyState
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text


type alias Entry =
    { revision : Int, actor : String, action : String, at : String, status : String }


type alias Model =
    { list : Remote (List Entry)
    , selected : Maybe Int
    , after : Remote Record
    , before : Remote Record
    , path : String
    }


type Msg
    = Listed (Result Failure (List Entry))
    | Select Int
    | After Int (Result Failure Record)
    | Before Int (Result Failure Record)


init : Model
init =
    { list = Remote.NotAsked, selected = Nothing, after = Remote.NotAsked, before = Remote.NotAsked, path = "" }


entryDecoder : Decoder Entry
entryDecoder =
    D.map5 Entry
        (D.field "revision" D.int)
        (D.oneOf [ D.field "actor" D.string, D.succeed "" ])
        (D.oneOf [ D.field "actionLabel" D.string, D.succeed "" ])
        (D.oneOf [ D.field "at" D.string, D.succeed "" ])
        (D.field "status" D.string)


{-| Ask for the stored revisions of the quotation (after the workspace loaded a new revision).
-}
load : (String -> String) -> String -> Model -> ( Model, Cmd Msg )
load scope id model =
    let
        path =
            scope ("quotations/" ++ id ++ "/revisions")
    in
    ( { model | path = path, list = Remote.refresh model.list }
    , Api.get path (D.field "items" (D.list entryDecoder)) Listed
    )


update : Msg -> Model -> ( Model, Cmd Msg, Maybe Failure )
update msg model =
    case msg of
        Listed (Ok entries) ->
            let
                latest =
                    List.map .revision entries |> List.maximum

                chosen =
                    case model.selected of
                        Just n ->
                            if List.any (\e -> e.revision == n) entries then
                                Just n

                            else
                                latest

                        Nothing ->
                            latest

                ( next, cmd ) =
                    choose entries chosen { model | list = Remote.settle model.list (Ok entries) }
            in
            ( next, cmd, Nothing )

        Listed (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, Just failure )

            else
                ( { model | list = Remote.settle model.list (Err (Api.failureProblem failure)) }, Cmd.none, Nothing )

        Select n ->
            case Remote.toMaybe model.list of
                Just entries ->
                    let
                        ( next, cmd ) =
                            choose entries (Just n) model
                    in
                    ( next, cmd, Nothing )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        After n result ->
            if model.selected == Just n then
                ( { model | after = settled model.after result }, Cmd.none, unauthorized result )

            else
                ( model, Cmd.none, Nothing )

        Before n result ->
            if model.selected == Just n then
                ( { model | before = settled model.before result }, Cmd.none, unauthorized result )

            else
                ( model, Cmd.none, Nothing )


settled : Remote Record -> Result Failure Record -> Remote Record
settled remote result =
    Remote.settle remote (Result.mapError Api.failureProblem result)


unauthorized : Result Failure a -> Maybe Failure
unauthorized result =
    case result of
        Err failure ->
            if failure.status == 401 then
                Just failure

            else
                Nothing

        Ok _ ->
            Nothing


{-| Choose a revision: ask for its snapshot and, when there is one, the stored revision before it.
-}
choose : List Entry -> Maybe Int -> Model -> ( Model, Cmd Msg )
choose entries chosen model =
    case chosen of
        Nothing ->
            ( { model | selected = Nothing, after = Remote.NotAsked, before = Remote.NotAsked }, Cmd.none )

        Just n ->
            let
                previous =
                    entries |> List.map .revision |> List.filter (\r -> r < n) |> List.maximum

                snapshot r toMsg =
                    Api.get (model.path ++ "/" ++ String.fromInt r) (D.field "record" Api.Records.recordDecoder) toMsg
            in
            ( { model | selected = Just n, after = Remote.refresh model.after, before = Remote.refresh model.before }
            , Cmd.batch
                [ snapshot n (After n)
                , case previous of
                    Just p ->
                        snapshot p (Before n)

                    Nothing ->
                        Cmd.none
                ]
            )


view : Context -> { toMsg : Msg -> msg, retry : msg } -> Model -> Html msg
view ctx config model =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 4 ]
        (RemoteView.view [ RemoteView.id "quotation-revisions", RemoteView.onRetry config.retry, RemoteView.settings ctx.settings ]
            model.list
            (\entries ->
                if List.isEmpty entries then
                    [ EmptyState.view [ EmptyState.title (A.noRevisions locale), EmptyState.settings ctx.settings ] ]

                else
                    [ Layout.row [ Layout.gap 2, Layout.wrap ]
                        (List.map (entryButton ctx config model) (List.reverse entries))
                    , diffView ctx entries model
                    ]
            )
        )


entryButton : Context -> { a | toMsg : Msg -> msg } -> Model -> Entry -> Html msg
entryButton ctx config model entry =
    Button.view
        [ if model.selected == Just entry.revision then
            Button.primary

          else
            Button.secondary
        , Button.small
        , Button.id ("revision-" ++ String.fromInt entry.revision)
        , Button.onClick (config.toMsg (Select entry.revision))
        , Button.settings ctx.settings
        ]
        (A.revisionLabel ctx.locale entry.revision entry.actor entry.action)


diffView : Context -> List Entry -> Model -> Html msg
diffView ctx entries model =
    let
        locale =
            ctx.locale

        when entry =
            Date.posixFromIso entry.at |> Maybe.map (Settings.dateTime ctx.settings) |> Maybe.withDefault entry.at

        selected =
            model.selected |> Maybe.andThen (\n -> List.filter (\e -> e.revision == n) entries |> List.head)
    in
    case ( selected, model.after ) of
        ( Just entry, Remote.Loaded after ) ->
            let
                before =
                    Remote.toMaybe model.before
            in
            Layout.stack [ Layout.gap 2 ]
                [ Text.caption (when entry ++ " · " ++ Copy.state locale ++ ": " ++ Status.name locale entry.status)
                , Text.strong
                    (case before of
                        Just b ->
                            A.compareWith locale b.revision after.revision

                        Nothing ->
                            A.firstRevision locale
                    )
                , Diff.viewStatic [ Diff.ariaLabel (A.revisionsLabel locale), Diff.settings ctx.settings ]
                    (Diff.fields (fieldsOf locale before after))
                ]

        _ ->
            Html.text ""


fieldsOf : Locale -> Maybe Record -> Record -> List { label : String, before : Maybe String, after : Maybe String }
fieldsOf locale before after =
    let
        pair label read =
            { label = label, before = Maybe.map read before, after = Just (read after) }

        lines record =
            lineList record |> List.map (\l -> ( l.id, l ))

        ids =
            (lines after |> List.map Tuple.first) ++ (before |> Maybe.map (lines >> List.map Tuple.first) |> Maybe.withDefault [])

        unique =
            List.foldl
                (\id acc ->
                    if List.member id acc then
                        acc

                    else
                        acc ++ [ id ]
                )
                []
                ids

        lineEntry n id =
            { label = A.fieldLine locale n
            , before = before |> Maybe.andThen (\b -> lines b |> lookup id |> Maybe.map (describe locale b))
            , after = lines after |> lookup id |> Maybe.map (describe locale after)
            }
    in
    [ pair (A.fieldStatus locale) (.status >> Status.name locale)
    , pair (A.fieldTitle locale) .title
    , pair (A.fieldTotal locale) (\r -> money locale r (int "total" r))
    , pair (A.fieldValidUntil locale) (text "validUntil" >> Date.Text.short locale)
    , pair (A.fieldPaymentTerms locale) (number "paymentTerms")
    , pair (A.fieldNote locale) (text "note")
    , pair (A.fieldLines locale) (lineList >> List.length >> String.fromInt)
    ]
        ++ List.indexedMap (\i id -> lineEntry (i + 1) id) unique


type alias Line =
    { id : String, product : String, quantity : Int, price : Int, discount : Int }


lookup : String -> List ( String, Line ) -> Maybe Line
lookup id lines =
    lines |> List.filter (\( i, _ ) -> i == id) |> List.head |> Maybe.map Tuple.second


describe : Locale -> Record -> Line -> String
describe locale record l =
    A.lineText locale
        l.product
        l.quantity
        (money locale record l.price)
        (if l.discount == 0 then
            ""

         else
            String.replace "." (Locale.decimalSeparator locale) (String.fromFloat (toFloat l.discount / 100))
        )


money : Locale -> Record -> Int -> String
money locale record minor =
    let
        currency =
            Money.currency (text "currency" record) |> Maybe.withDefault Money.nok
    in
    Money.fromMinor currency minor |> Maybe.map (Money.toString locale) |> Maybe.withDefault ""


int : String -> Record -> Int
int key record =
    Dict.get key record.data |> Maybe.andThen (D.decodeValue D.int >> Result.toMaybe) |> Maybe.withDefault 0


lineList : Record -> List Line
lineList record =
    Dict.get "lines" record.data
        |> Maybe.andThen
            (D.decodeValue
                (D.list
                    (D.map5 Line
                        (D.field "id" D.string)
                        (D.oneOf [ D.field "productTitle" D.string, D.field "product" D.string ])
                        (D.field "quantity" D.int)
                        (D.field "price" D.int)
                        (D.oneOf [ D.field "discount" D.int, D.succeed 0 ])
                    )
                )
                >> Result.toMaybe
            )
        |> Maybe.withDefault []


text : String -> Record -> String
text key record =
    Api.Records.stringData key record


number : String -> Record -> String
number key record =
    Dict.get key record.data |> Maybe.andThen (D.decodeValue D.int >> Result.toMaybe) |> Maybe.map String.fromInt |> Maybe.withDefault ""
