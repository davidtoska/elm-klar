module Page.OrgHome exposing (Model, Msg, enter, init, update, view)

{-| The organisation home (screen 4, S22): what a member sees first. The meters of the month
with their projection, the next invoice, the rows this role can act on, and for a new
organisation a setup checklist with its progress.
-}

import Api
import Api.Billing exposing (Next(..))
import Api.Home as Home exposing (Attention, Checklist, ChecklistItem, Home)
import Context exposing (Context, Out(..))
import Copy.Change as ChangeTexts
import Copy.Dashboard as Texts
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Card as Card
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Usage as Usage
import Route exposing (Route)
import Ui


type alias Model =
    { tenantId : Int
    , home : Remote Home
    }


type Msg
    = Got (Result Api.Failure Home)
    | Retry


init : Model
init =
    { tenantId = 0, home = Remote.NotAsked }


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context tenantId model =
    let
        base =
            if model.tenantId == tenantId then
                model

            else
                { init | tenantId = tenantId }
    in
    ( { base | home = Remote.refresh base.home }, fetch context tenantId, [] )


fetch : Context -> Int -> Cmd Msg
fetch context tenantId =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = "/api/tenants/" ++ String.fromInt tenantId ++ "/home"
        , key = ""
        , body = Nothing
        , decoder = Home.decoder
        , toMsg = Got
        }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        Got (Ok home) ->
            ( { model | home = Remote.settle model.home (Ok home) }, Cmd.none, [] )

        Got (Err failure) ->
            ( { model | home = Remote.settle model.home (Err (Api.toProblem failure)) }
            , Cmd.none
            , if failure.status == 401 then
                [ SessionEnded ]

              else
                []
            )

        Retry ->
            ( { model | home = Remote.refresh model.home }, fetch context model.tenantId, [] )


rowRoute : Int -> Attention -> Route
rowRoute tenantId row =
    case ( row.kind, String.toInt row.ref ) of
        ( "invoiceOverdue", _ ) ->
            Route.TenantBilling tenantId

        ( "keyExpiring", _ ) ->
            Route.TenantApiKeys tenantId

        ( "endpointDisabled", Just endpoint ) ->
            Route.TenantEndpoint tenantId endpoint

        ( "endpointDisabled", Nothing ) ->
            Route.TenantWebhooks tenantId

        _ ->
            Route.TenantInvitations tenantId


stepRoute : Int -> String -> Route
stepRoute tenantId key =
    case key of
        "inviteColleague" ->
            Route.TenantInviteNew tenantId

        "createKey" ->
            Route.TenantApiKeyNew tenantId

        _ ->
            Route.TenantWebhooks tenantId


attentionCard : Context -> Int -> List Attention -> Html Msg
attentionCard context tenantId rows =
    let
        locale =
            Settings.locale context.settings
    in
    Card.view [ Card.title (Texts.homeAttention locale) ]
        [ Html.div [ Attr.id "home-attention" ]
            [ if List.isEmpty rows then
                Text.paragraph (Texts.homeAttentionEmpty locale)

              else
                ListItem.list [ ListItem.ariaLabel (Texts.homeAttention locale) ]
                    (List.map
                        (\row ->
                            ListItem.view
                                [ ListItem.href (Route.href (rowRoute tenantId row))
                                , ListItem.icon Icon.warning
                                , ListItem.accent Theme.Warning
                                , ListItem.secondary row.subject
                                ]
                                (Texts.homeRow locale row)
                        )
                        rows
                    )
            ]
        ]


checklistCard : Context -> Int -> Checklist -> Html Msg
checklistCard context tenantId checklist =
    let
        locale =
            Settings.locale context.settings

        total =
            List.length checklist.items

        item entry =
            ListItem.view
                ([ ListItem.icon
                    (if entry.done then
                        Icon.check

                     else
                        Icon.circle
                    )
                 , ListItem.id ("home-step-" ++ entry.key)
                 ]
                    ++ (if entry.can && not entry.done then
                            [ ListItem.href (Route.href (stepRoute tenantId entry.key)) ]

                        else
                            []
                       )
                )
                (Texts.checklistItem locale entry.key)
    in
    Card.view [ Card.title (Texts.checklistTitle locale) ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Progress.view
                [ Progress.outOf checklist.done total
                , Progress.ariaLabel (Texts.checklistTitle locale)
                , Progress.showValue
                , Progress.settings context.settings
                ]
            , Html.div [ Attr.id "home-checklist" ] [ ListItem.list [ ListItem.ariaLabel (Texts.checklistTitle locale) ] (List.map item checklist.items) ]
            ]
        ]


invoiceCard : Context -> Int -> Maybe Next -> Html Msg
invoiceCard context tenantId upcoming =
    let
        locale =
            Settings.locale context.settings

        none text =
            Card.view [ Card.title (Texts.nextInvoice locale) ] [ Layout.stack [ Layout.id "home-next-invoice" ] [ Text.paragraph text ] ]
    in
    case upcoming of
        Just (NextInvoice next) ->
            Stat.view
                [ Stat.label (Texts.nextInvoice locale)
                , Stat.icon Icon.fileText
                , Stat.id "home-next-invoice"
                , Stat.settings context.settings
                , Stat.money next.total
                , Stat.caption (Format.date locale next.issueOn)
                , Stat.href (Link.internal (Route.href (Route.TenantBilling tenantId)))
                ]

        Nothing ->
            none (Texts.nextInvoiceNone locale)

        Just (SubscriptionEnds date) ->
            none (ChangeTexts.noneEnds locale (Format.date locale date))

        Just (MovesToFree date) ->
            none (ChangeTexts.noneFree locale (Format.date locale date))


body : Context -> Int -> Home -> List (Html Msg)
body context tenantId home =
    [ Layout.grid [ Layout.minColumn 280, Layout.gap 3 ]
        (List.map (Usage.meterView context) home.usage.meters ++ [ Usage.seatsMeter context home.usage ])
    , Layout.grid [ Layout.minColumn 320, Layout.gap 3 ]
        ([ invoiceCard context tenantId home.upcoming
         , attentionCard context tenantId home.attention
         ]
            ++ (if home.checklist.done < List.length home.checklist.items then
                    [ checklistCard context tenantId home.checklist ]

                else
                    []
               )
        )
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header = Ui.pageHeader { title = Texts.homeTitle locale, subtitle = "", actions = [] }
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ] model.home (body context model.tenantId))
    }
