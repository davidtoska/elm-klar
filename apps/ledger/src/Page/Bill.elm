module Page.Bill exposing (Model, Msg, init, update, view)

{-| One bill (screen 36): the facts, its lines, and the steps of its life: Submit (the person who
entered it), Approve and Reject (anyone else with the right; the author's button is disabled with
its reason, and the server answers 403 too), Void, and Edit while it is a draft or rejected.
Approval posts the bill to accounts payable.
-}

import Api
import Api.Bills exposing (Bill)
import Copy
import Copy.Bills as B
import Copy.Customers as Words
import Copy.Lists as Lists
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Theme as Theme
import Route
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , bill : Remote Bill
    , keys : Api.Keys
    , failure : Maybe String
    , table : Table.State Int
    }


type Msg
    = Got (Result Api.Failure Bill)
    | Reload
    | Act String
    | Done (Result Api.Failure Bill)
    | TableMsg Table.Msg


init : String -> Int -> ( Model, Cmd Msg )
init seed id =
    ( { id = id, bill = Remote.NotAsked |> Remote.refresh, keys = Api.initKeys (seed ++ "-bill"), failure = Nothing, table = Table.init "bill-lines-table" }, load id )


load : Int -> Cmd Msg
load id =
    Ui.get ("/api/bills/" ++ String.fromInt id) Api.Bills.billDecoder Got


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        Got result ->
            let
                ( bill, effect ) =
                    Ui.settle model.bill result
            in
            ( { model | bill = bill }, Cmd.none, effect )

        Reload ->
            ( { model | bill = Remote.refresh model.bill, failure = Nothing }, load model.id, NoEffect )

        Act action ->
            let
                ( key, keys ) =
                    Api.takeKey model.keys
            in
            ( { model | keys = keys, failure = Nothing }
            , Api.requestIn (Settings.locale settings)
                { method = "POST"
                , path = "/api/bills/" ++ String.fromInt model.id ++ "/" ++ action
                , key = key
                , body = Just (Encode.object [])
                , decoder = Api.Bills.billDecoder
                , toMsg = Done
                }
            , NoEffect
            )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        Done result ->
            case result of
                Ok bill ->
                    ( { model | bill = Remote.Loaded bill, keys = Api.settleKey result model.keys }, Cmd.none, NoEffect )

                Err failure ->
                    ( { model | keys = Api.settleKey result model.keys, failure = Just failure.message }, Cmd.none, Ui.unauthorized failure )


view : Settings -> Int -> List String -> Model -> Html Msg
view settings userId permissions model =
    let
        locale =
            Settings.locale settings

        title =
            Remote.toMaybe model.bill |> Maybe.map .number |> Maybe.withDefault (B.bill locale)

        badges =
            case Remote.toMaybe model.bill of
                Just b ->
                    [ Badge.status (tone b.status) (B.statusName locale b.status) ]

                Nothing ->
                    []
    in
    Layout.stack [ Layout.gap 4 ]
        (Ui.pageHeader settings
            { title = title
            , subtitle = ""
            , back = Just ( Route.href Route.Bills, B.bills locale )
            , actions = Remote.toMaybe model.bill |> Maybe.map (actions settings userId permissions) |> Maybe.withDefault []
            , badges = badges
            }
            :: (case model.failure of
                    Just message ->
                        [ Alert.view [ Alert.tone Theme.Danger, Alert.id "bill-failure", Alert.settings settings ] message ]

                    Nothing ->
                        []
               )
            ++ RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                model.bill
                (\b -> [ facts settings b, linesCard settings model.table b ])
        )


tone : String -> Theme.Tone
tone status =
    case status of
        "approved" ->
            Theme.Success

        "submitted" ->
            Theme.Warning

        "rejected" ->
            Theme.Danger

        _ ->
            Theme.Neutral


actions : Settings -> Int -> List String -> Bill -> List (Html Msg)
actions settings userId permissions bill =
    let
        locale =
            Settings.locale settings

        may permission =
            List.member permission permissions

        button id icon label msg =
            Button.view [ Button.settings settings, Button.id id, Button.icon icon, Button.onClick msg ] label

        editable =
            bill.status == "draft" || bill.status == "rejected"

        own =
            bill.enteredBy == userId
    in
    List.concat
        [ if may "bill.enter" && editable then
            [ Button.view
                [ Button.settings settings
                , Button.id "bill-edit"
                , Button.secondary
                , Button.icon Icon.edit
                , Button.href (Link.internal (Route.href (Route.BillEdit bill.id)))
                ]
                (Words.edit locale)
            , button "bill-submit" Icon.check (B.submit locale) (Act "submit")
            ]

          else
            []
        , if may "bill.approve" && bill.status == "submitted" then
            [ Button.view
                [ Button.settings settings
                , Button.id "bill-approve"
                , Button.icon Icon.check
                , Button.disabled own
                , Button.onClick (Act "approve")
                ]
                (B.approve locale)
            , Button.view
                [ Button.settings settings
                , Button.id "bill-reject"
                , Button.secondary
                , Button.disabled own
                , Button.onClick (Act "reject")
                ]
                (B.reject locale)
            ]

          else
            []
        , if may "bill.enter" && bill.status /= "approved" && bill.status /= "void" then
            [ Button.view [ Button.settings settings, Button.id "bill-void", Button.secondary, Button.onClick (Act "void") ] (B.void locale) ]

          else
            []
        ]


facts : Settings -> Bill -> Html Msg
facts settings b =
    let
        locale =
            Settings.locale settings

        own =
            Html.text ""
    in
    Card.view [ Card.title (B.bill locale), Card.headingLevel 2, Card.id "bill-facts" ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
            [ DescriptionList.text (B.supplier locale) b.supplierName
            , DescriptionList.text (B.supplierRef locale) b.supplierRef
            , DescriptionList.text (B.billDate locale) (Ui.date settings b.billDate)
            , DescriptionList.text (B.dueDate locale) (Ui.date settings b.dueDate)
            , DescriptionList.maybe (B.memo locale)
                (if String.isEmpty b.memo then
                    Nothing

                 else
                    Just b.memo
                )
            ]
        , own
        ]


linesCard : Settings -> Table.State Int -> Bill -> Html Msg
linesCard settings table b =
    let
        locale =
            Settings.locale settings
    in
    Card.view [ Card.title (B.lines locale), Card.headingLevel 2, Card.id "bill-lines" ]
        [ Table.view TableMsg
            [ Table.ariaLabel (B.lines locale)
            , Table.settings settings
            , Table.columns
                [ Table.text (Table.columnId "description") (B.description locale) .description [ Table.minWidth 200, Table.unsortable ]
                , Table.text (Table.columnId "account") (B.account locale) .accountCode [ Table.width 110, Table.unsortable ]
                , Table.text (Table.columnId "vatCode") (B.vatCode locale) .vatCode [ Table.width 100, Table.unsortable ]
                , Table.money (Table.columnId "net") (B.amount locale) .net [ Table.unsortable ]
                , Table.money (Table.columnId "vat") (B.vat locale) .vat [ Table.unsortable ]
                ]
            , Table.rowId Ids.int .index
            , Table.remote (Remote.Loaded b.lines)
            ]
            table
        ]
