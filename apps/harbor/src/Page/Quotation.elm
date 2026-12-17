module Page.Quotation exposing (Config, Model, Msg, Out(..), init, load, save, update, view)

{-| Screen 7, Quotation workspace (H13, signature A): the header with the role's actions, the
line part (`Page.Lines`: grid, error summary, totals), the availability summary of the saved
lines. Copied from `Page.Order`: it asks for its own detail to read the typed `view` block.
-}

import Api exposing (Failure)
import Api.Records exposing (Action, Detail)
import Availability
import Command
import Context exposing (Context)
import Copy
import Copy.Quotation as Q
import Copy.Sales as T
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Money as Money
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Theme as Theme
import Page.Lines as Lines
import Route
import Ui


type alias QuoteView =
    { lines : List Lines.Row
    , sites : List { id : String, name : String }
    , status : String
    , editable : Bool
    , currency : String
    , validUntil : String
    , availability : List Availability.Line
    }


type alias Model =
    { quote : Remote ( Detail, QuoteView )
    , lines : Lines.Model
    , review : Bool
    }


type Msg
    = Loaded (Result Failure ( Detail, QuoteView ))
    | LinesMsg Lines.Msg


type Out
    = Stay
    | SignedOut Failure
    | Review Action


init : Model
init =
    { quote = Remote.NotAsked, lines = Lines.init "quotation-lines", review = False }


load : (String -> String) -> String -> Model -> ( Model, Cmd Msg )
load scope id model =
    ( { model | quote = Remote.refresh model.quote }
    , Api.get (scope ("quotations/" ++ id)) (D.map2 Tuple.pair Api.Records.detailDecoder (D.field "view" viewDecoder)) Loaded
    )


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx scope msg model =
    case msg of
        Loaded (Ok (( detail, quote ) as answer)) ->
            let
                sameRevision =
                    Remote.toMaybe model.quote |> Maybe.map (\( d, _ ) -> d.record.id == detail.record.id && d.record.revision == detail.record.revision) |> Maybe.withDefault False
            in
            -- After "Save and request review" the reloaded revision opens the server's `submit` form.
            -- The workspace timer asks again: an unchanged revision keeps what is typed in the grid.
            ( { model
                | quote = Remote.settle model.quote (Ok answer)
                , lines =
                    if sameRevision then
                        model.lines

                    else
                        Lines.setRows quote.lines model.lines
                , review = False
              }
            , Cmd.none
            , case ( model.review, List.filter (\a -> a.id == "submit") detail.actions ) of
                ( True, submit :: _ ) ->
                    Review submit

                _ ->
                    Stay
            )

        Loaded (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, SignedOut failure )

            else
                ( { model | quote = Remote.settle model.quote (Err (Api.failureProblem failure)) }, Cmd.none, Stay )

        LinesMsg inner ->
            case Remote.toMaybe model.quote of
                Just ( detail, quote ) ->
                    let
                        ( lines, cmd, out ) =
                            Lines.update ctx quote.sites (currencyOf quote) { scope = scope, keySeed = ctx.keySeed, path = "quotations/" ++ detail.record.id ++ "/commands", revision = detail.record.revision } inner model.lines
                    in
                    case out of
                        Lines.Saved ->
                            load scope detail.record.id { model | lines = lines } |> (\( m, c ) -> ( m, Cmd.batch [ Cmd.map LinesMsg cmd, c ], Stay ))

                        Lines.SavedForReview ->
                            load scope detail.record.id { model | lines = lines, review = True } |> (\( m, c ) -> ( m, Cmd.batch [ Cmd.map LinesMsg cmd, c ], Stay ))

                        Lines.Unauthorized failure ->
                            ( { model | lines = lines }, Cmd.map LinesMsg cmd, SignedOut failure )

                        Lines.Idle ->
                            ( { model | lines = lines }, Cmd.map LinesMsg cmd, Stay )

                Nothing ->
                    ( model, Cmd.none, Stay )


{-| The `Mod+S` of the workspace: Save of the line part.
-}
save : Msg
save =
    LinesMsg Lines.save


viewDecoder : Decoder QuoteView
viewDecoder =
    D.map7 QuoteView
        (D.field "lines" (D.list Lines.rowDecoder))
        (D.field "sites" (D.list (D.map2 (\i n -> { id = i, name = n }) (D.field "id" D.string) (D.field "name" D.string))))
        (D.field "status" D.string)
        (D.field "editable" D.bool)
        (D.field "currency" D.string)
        (D.field "validUntil" D.string)
        (D.field "lines" (D.list (D.field "availability" Availability.decoder)))


type alias Config msg =
    { toMsg : Msg -> msg
    , command : Command.Msg -> msg
    , refresh : msg
    , editor : Html msg
    , blocked : Bool
    }


view : Context -> Config msg -> Model -> Html msg
view ctx config model =
    let
        org =
            ctx.user.actor.org

        title =
            Remote.toMaybe model.quote |> Maybe.map (Tuple.first >> .record >> .title) |> Maybe.withDefault (Copy.kind ctx.locale "quotations")
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink { href = Route.href (Route.forKind org "quotations"), label = Copy.kind ctx.locale "quotations" }
            , PageHeader.actions (Remote.toMaybe model.quote |> Maybe.map (Tuple.first >> .actions >> List.filter (\a -> a.id /= "set-lines") >> List.map (actionButton ctx config)) |> Maybe.withDefault [])
            ]
        , config.editor
        , Layout.stack [] (RemoteView.view [ RemoteView.id "quotation-detail", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] model.quote (body ctx config model))
        ]


actionButton : Context -> Config msg -> Action -> Html msg
actionButton ctx config action =
    Button.view [ Button.secondary, Button.id ("action-" ++ action.id), Button.disabled config.blocked, Button.onClick (config.command (Command.OpenAction action)), Button.settings ctx.settings ] action.label


body : Context -> Config msg -> Model -> ( Detail, QuoteView ) -> List (Html msg)
body ctx config model ( detail, quote ) =
    let
        locale =
            ctx.locale
    in
    [ Layout.row [ Layout.gap 3, Layout.wrap ]
        [ Badge.status (Ui.statusTone quote.status) (Copy.state locale ++ ": " ++ quote.status)
        , Html.text (Q.validUntil locale quote.validUntil)
        ]
    , if quote.editable && List.member quote.status [ "in review", "approved" ] then
        Alert.view [ Alert.tone Theme.Warning, Alert.id "quotation-returns-to-draft", Alert.title (Q.returnsToDraftTitle locale), Alert.settings ctx.settings ] (Q.returnsToDraft locale)

      else if not quote.editable then
        Alert.view [ Alert.tone Theme.Info, Alert.id "quotation-read-only", Alert.settings ctx.settings ] (Q.readOnly locale quote.status)

      else
        Html.text ""
    , if List.isEmpty quote.availability then
        Html.text ""

      else
        Alert.view
            [ Alert.tone
                (if List.any (\a -> a.short > 0) quote.availability then
                    Theme.Warning

                 else
                    Theme.Success
                )
            , Alert.id "quotation-availability"
            , Alert.settings ctx.settings
            ]
            (Availability.summary locale quote.availability)
    , Lines.view ctx
        { toMsg = LinesMsg >> config.toMsg
        , sites = quote.sites
        , currency = currencyOf quote
        , editable = quote.editable && not config.blocked
        , canReview = List.any (\a -> a.id == "submit") detail.actions
        , saveLabel =
            if List.member quote.status [ "in review", "approved" ] then
                Q.saveAndReturn locale

            else
                Q.save locale
        }
        model.lines
    , Html.text (T.revision locale detail.record.revision)
    ]


currencyOf : QuoteView -> Money.Currency
currencyOf quote =
    Money.currency quote.currency |> Maybe.withDefault Money.nok
