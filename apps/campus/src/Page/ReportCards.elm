module Page.ReportCards exposing (Model, Msg, init, overlays, update, view)

{-| Screen 24, the report cards of a term: a term `Select`, one row per homeroom group grouped by year
level (students, draft, published) with Publish for a group and for all, and the cards of the chosen
group below, each a link to the card. Publishing asks first.
-}

import Api
import Api.ReportCards as Data exposing (Group, Listing, Term)
import Context exposing (Context)
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Plural
import Route
import RouteTitle
import Ui exposing (Effect(..))


type alias Model =
    { terms : Remote (List Term)
    , termSelect : Select.State Int
    , term : Maybe Int
    , group : Maybe Int
    , data : Remote Listing
    , table : Table.State Int
    , confirm : ConfirmDialog.State
    , pending : Maybe Int
    , all : Bool
    , busy : Bool
    , failure : Maybe String
    , keys : KlarApi.Keys
    }


type Msg
    = GotTerms (Result Remote.Problem (List Term))
    | GotListing (Result Remote.Problem Listing)
    | TermMsg (Select.Msg Int)
    | TableMsg Table.Msg
    | ShowGroup Int
    | AskPublish (Maybe Int)
    | ConfirmMsg ConfirmDialog.Msg
    | DoPublish
    | CancelPublish
    | Published (KlarApi.Reply Data.Published)
    | Dismiss
    | Retry


init : Context -> String -> ( Model, Cmd Msg )
init context nonce =
    ( { terms = Remote.Loading
      , termSelect = Select.init "cards-term"
      , term = Nothing
      , group = Nothing
      , data = Remote.Loading
      , table = Table.init "cards-groups"
      , confirm = ConfirmDialog.init "cards-confirm"
      , pending = Nothing
      , all = False
      , busy = False
      , failure = Nothing
      , keys = KlarApi.keys nonce
      }
    , Cmd.batch
        [ loadTerms context
        , load context Nothing Nothing
        ]
    )


loadTerms : Context -> Cmd Msg
loadTerms context =
    Ui.get context.settings "/api/terms" Data.termsDecoder GotTerms


load : Context -> Maybe Int -> Maybe Int -> Cmd Msg
load context term group =
    Ui.get context.settings
        ("/api/report-cards?"
            ++ String.join "&"
                (List.filterMap identity
                    [ Maybe.map (\t -> "term=" ++ String.fromInt t) term
                    , Maybe.map (\g -> "group=" ++ String.fromInt g) group
                    ]
                )
        )
        Data.listingDecoder
        GotListing


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    case msg of
        GotTerms result ->
            let
                ( terms, effect ) =
                    Ui.settle model.terms result
            in
            ( { model | terms = terms }, Cmd.none, effect )

        GotListing result ->
            let
                ( data, effect ) =
                    Ui.settle model.data result

                term =
                    data |> Remote.toMaybe |> Maybe.map .termId
            in
            ( { model
                | data = data
                , term = term
                , termSelect = Select.setValue term model.termSelect
              }
            , Cmd.none
            , effect
            )

        TermMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.termSelect

                term =
                    Select.value select
            in
            if term /= model.term && term /= Nothing then
                ( { model | termSelect = select, term = term, group = Nothing, data = Remote.refresh model.data }
                , Cmd.batch [ Cmd.map TermMsg cmd, load context term Nothing ]
                , NoEffect
                )

            else
                ( { model | termSelect = select }, Cmd.map TermMsg cmd, NoEffect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        ShowGroup id ->
            ( { model | group = Just id, data = Remote.refresh model.data }, load context model.term (Just id), NoEffect )

        AskPublish which ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.open (Maybe.withDefault "cards-publish-all" (Maybe.map (\g -> "cards-publish-" ++ String.fromInt g) which)) model.confirm
            in
            ( { model | confirm = confirm, pending = which, all = which == Nothing }, Cmd.map ConfirmMsg cmd, NoEffect )

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, NoEffect )

        CancelPublish ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.close model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, NoEffect )

        DoPublish ->
            case model.term of
                Just term ->
                    let
                        -- it publishes the drafts there are now, which the body does not name
                        ( keys, sending ) =
                            Api.writeAnew
                                { language = Context.language settings
                                , method = "POST"
                                , path = "/api/report-cards/publish"
                                , body =
                                    Just
                                        (Encode.object
                                            (( "termId", Encode.int term )
                                                :: (case model.pending of
                                                        Just g ->
                                                            [ ( "groupId", Encode.int g ) ]

                                                        Nothing ->
                                                            []
                                                   )
                                            )
                                        )
                                , decoder = Data.publishedDecoder
                                , toMsg = Published
                                }
                                model.keys

                        ( confirm, cmd ) =
                            ConfirmDialog.close model.confirm
                    in
                    ( { model | confirm = confirm, busy = True, failure = Nothing, keys = keys }
                    , Cmd.batch [ sending, Cmd.map ConfirmMsg cmd ]
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Published reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | busy = False, keys = keys }
            in
            case result of
                Ok done ->
                    ( { settled | data = Remote.refresh model.data }
                    , load context model.term model.group
                    , if done.published == 0 then
                        Notice (text locale "Vitnemålene var utstedt fra før" "The report cards were published already")
                            (text locale "Ingen kladd var igjen. Foresatte ser vitnemålene." "No draft was left. The guardians see the report cards.")

                      else
                        Notice (text locale "Vitnemålene er utstedt" "Report cards published")
                            (Plural.count locale done.published { nb = ( "vitnemål er synlig for foresatte.", "vitnemål er synlige for foresatte." ), en = ( "report card is visible to guardians.", "report cards are visible to guardians." ) })
                    )

                Err failure ->
                    ( { settled | failure = Just (Api.reason locale failure) }, Cmd.none, Ui.ended result )

        Dismiss ->
            ( { model | failure = Nothing }, Cmd.none, NoEffect )

        Retry ->
            ( { model | data = Remote.refresh model.data, terms = Remote.refresh model.terms }
            , Cmd.batch [ loadTerms context, load context model.term model.group ]
            , NoEffect
            )


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings
    in
    [ ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.message
            (if model.all then
                text locale "Alle kladder i terminen utstedes og kan ikke endres etterpå." "All draft cards of this term are published and cannot be changed afterwards."

             else
                text locale "Kladdene i klassen utstedes og kan ikke endres etterpå." "The draft cards of this group are published and cannot be changed afterwards."
            )
        , ConfirmDialog.confirmLabel (text locale "Utsted" "Publish")
        , ConfirmDialog.cancelLabel (text locale "Avbryt" "Cancel")
        , ConfirmDialog.onConfirm DoPublish
        , ConfirmDialog.onCancel CancelPublish
        , ConfirmDialog.settings context.settings
        ]
        model.confirm
        (text locale "Utstede vitnemål" "Publish report cards")
    ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        canPublish =
            Context.can context "reportcard.publish"

        groupRows =
            Remote.map .groups model.data

        noDrafts =
            groupRows |> Remote.withDefault [] |> List.all (\g -> g.draft == 0)

        columns =
            [ Table.text (Table.columnId "year") (tx "Trinn" "Year") (\g -> tx "Trinn " "Year " ++ String.fromInt g.yearLevel) [ Table.width 110 ]
            , Table.text (Table.columnId "name") (tx "Klasse" "Group") .name [ Table.width 120 ]
            , Table.int (Table.columnId "students") (tx "Elever" "Students") .students [ Table.alignRight, Table.width 110 ]
            , Table.int (Table.columnId "draft") (tx "Kladder" "Drafts") .draft [ Table.alignRight, Table.width 110 ]
            , Table.int (Table.columnId "published") (tx "Utstedt" "Published") .published [ Table.alignRight, Table.width 110 ]
            , Table.custom (Table.columnId "actions") (tx "Handlinger" "Actions") (actions settings locale canPublish model.busy) [ Table.minWidth 220 ]
            ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = RouteTitle.title locale Route.ReportCards
            , subtitle = tx "Vitnemål per klasse. Kladder kan få kommentar fra kontaktlæreren til de utstedes." "Report cards per group. A draft takes the homeroom comment until it is published."
            , back = Nothing
            , actions =
                if canPublish then
                    [ Button.view
                        [ Button.id "cards-publish-all"
                        , Button.primary
                        , Button.disabled model.busy
                        , Button.ariaDisabled noDrafts
                        , Button.title
                            (if noDrafts then
                                tx "Terminen har ingen kladder å utstede." "The term has no draft to publish."

                             else
                                ""
                            )
                        , Button.onClick (AskPublish Nothing)
                        , Button.settings settings
                        ]
                        (tx "Utsted alle" "Publish all")
                    ]

                else
                    []
            , badges = []
            }
        , Select.view TermMsg
            [ Select.label (tx "Termin" "Term")
            , Select.remote (Remote.map (List.map (\t -> Select.option t.id t.name)) model.terms)
            , Select.onRetry Retry
            , Select.settings settings
            ]
            model.termSelect
        , case model.failure of
            Just message ->
                Alert.view [ Alert.id "cards-error", Alert.tone Theme.Danger, Alert.onDismiss Dismiss, Alert.settings settings ] message

            Nothing ->
                Html.text ""
        , Table.view TableMsg
            [ Table.ariaLabel (tx "Klasser med vitnemål" "Groups with report cards")
            , Table.settings settings
            , Table.columns columns
            , Table.rowId Ids.int .id
            , Table.groupBy (Table.columnId "year")
            , Table.groupOrder .yearLevel
            , Table.remote groupRows
            , Table.onRetry Retry
            ]
            model.table
        , case model.group of
            Just group ->
                cardList settings locale model group

            Nothing ->
                Text.secondary (tx "Velg en klasse for å se vitnemålene." "Choose a group to see its cards.")
        ]


actions : Settings.Settings -> Locale -> Bool -> Bool -> Group -> Html Msg
actions settings locale canPublish busy g =
    Layout.row [ Layout.gap 2 ]
        (Button.view
            [ Button.id ("cards-show-" ++ String.fromInt g.id)
            , Button.secondary
            , Button.onClick (ShowGroup g.id)
            , Button.settings settings
            ]
            (text locale "Vis" "Show")
            :: (if canPublish && g.draft > 0 then
                    [ Button.view
                        [ Button.id ("cards-publish-" ++ String.fromInt g.id)
                        , Button.secondary
                        , Button.disabled busy
                        , Button.onClick (AskPublish (Just g.id))
                        , Button.settings settings
                        ]
                        (text locale "Utsted" "Publish")
                    ]

                else
                    []
               )
        )


cardList : Settings.Settings -> Locale -> Model -> Int -> Html Msg
cardList settings locale model group =
    case Remote.toMaybe model.data of
        Just listing ->
            Layout.stack [ Layout.gap 1 ]
                ((if List.isEmpty listing.items then
                    Text.secondary (text locale "Klassen har ingen vitnemål i terminen." "The group has no report cards in this term.")

                  else
                    Layout.row []
                        [ Button.view
                            [ Button.secondary
                            , Button.id "cards-print-all"
                            , Button.href (Link.internal (Route.href Route.PrintReportCards ++ "?term=" ++ String.fromInt listing.termId ++ "&group=" ++ String.fromInt group))
                            , Button.newTab
                            , Button.settings settings
                            ]
                            (text locale "Skriv ut alle" "Print all")
                        ]
                 )
                    :: List.map
                        (\item ->
                            Layout.row [ Layout.gap 3 ]
                                [ ListKit.link settings (Route.ReportCard item.id) (item.name ++ " (" ++ item.number ++ ")")
                                , Text.secondary
                                    (if item.status == "published" then
                                        text locale "Utstedt" "Published"

                                     else
                                        text locale "Kladd" "Draft"
                                    )
                                ]
                        )
                        listing.items
                )

        Nothing ->
            Html.text ""
