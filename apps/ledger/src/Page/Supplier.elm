module Page.Supplier exposing (Model, Msg, init, update, view)

{-| One supplier (screen 32): the facts, the figures from the journal (postings and the last one)
and Edit for whoever may manage suppliers. Bills and payments arrive with the bill slices.
-}

import Api
import Api.Suppliers exposing (Supplier)
import Copy
import Copy.Customers as Words
import Copy.Lists as Lists
import Copy.Suppliers as S
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Theme as Theme
import Route
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , supplier : Remote Supplier
    }


type Msg
    = Got (Result Api.Failure Supplier)
    | Reload


init : Int -> ( Model, Cmd Msg )
init id =
    ( { id = id, supplier = Remote.NotAsked |> Remote.refresh }, load id )


load : Int -> Cmd Msg
load id =
    Ui.get ("/api/suppliers/" ++ String.fromInt id) Api.Suppliers.supplierDecoder Got


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        Got result ->
            let
                ( supplier, effect ) =
                    Ui.settle model.supplier result
            in
            ( { model | supplier = supplier }, Cmd.none, effect )

        Reload ->
            ( { model | supplier = Remote.refresh model.supplier }, load model.id, NoEffect )


view : Settings -> List String -> Model -> Html Msg
view settings permissions model =
    let
        locale =
            Settings.locale settings

        title =
            Remote.toMaybe model.supplier |> Maybe.map .name |> Maybe.withDefault (S.suppliers locale)

        edit =
            if Ui.roleOf permissions "supplier.manage" then
                [ Button.view
                    [ Button.settings settings
                    , Button.id "supplier-edit"
                    , Button.icon Icon.edit
                    , Button.href (Link.internal (Route.href (Route.SupplierEdit model.id)))
                    ]
                    (Words.edit locale)
                ]

            else
                []

        badges =
            case Remote.toMaybe model.supplier of
                Just s ->
                    [ Badge.status
                        (if s.active then
                            Theme.Success

                         else
                            Theme.Neutral
                        )
                        s.number
                    ]

                Nothing ->
                    []
    in
    Layout.stack [ Layout.gap 4 ]
        (Ui.pageHeader settings { title = title, subtitle = "", back = Just ( Route.href Route.Suppliers, S.suppliers locale ), actions = edit, badges = badges }
            :: RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                model.supplier
                (\s -> [ stats settings s, facts settings s ])
        )


stats : Settings -> Supplier -> Html Msg
stats settings s =
    let
        locale =
            Settings.locale settings
    in
    Stat.row
        [ Stat.view [ Stat.label (S.postings locale), Stat.id "supplier-postings", Stat.int s.postings, Stat.settings settings ]
        , Stat.view [ Stat.label (S.lastPosting locale), Stat.id "supplier-last", Stat.value (Ui.date settings s.lastPosting |> orDash), Stat.settings settings ]
        ]


orDash : String -> String
orDash text =
    if String.isEmpty text then
        "-"

    else
        text


facts : Settings -> Supplier -> Html Msg
facts settings s =
    let
        locale =
            Settings.locale settings

        nonEmpty text =
            if String.isEmpty text then
                Nothing

            else
                Just text
    in
    Card.view [ Card.title (S.suppliers locale), Card.headingLevel 2, Card.id "supplier-facts" ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
            [ DescriptionList.text (Lists.name locale) s.name
            , DescriptionList.maybe (Words.email locale) (nonEmpty s.email)
            , DescriptionList.text (Lists.country locale) s.country
            , DescriptionList.text (Lists.currency locale) s.currency
            , DescriptionList.maybe (Words.orgNo locale) (nonEmpty s.orgNo)
            , DescriptionList.maybe (Words.address locale) (nonEmpty (String.join ", " (List.filter (not << String.isEmpty) [ s.address, String.trim (s.postalCode ++ " " ++ s.city) ])))
            , DescriptionList.maybe (S.bankAccount locale) (nonEmpty s.bankAccountNo)
            , DescriptionList.maybe (S.iban locale) (nonEmpty s.iban)
            , DescriptionList.text (Words.paymentDays locale) (Words.days locale s.paymentDays)
            , DescriptionList.maybe (S.defaultAccount locale) (nonEmpty s.defaultAccount)
            , DescriptionList.maybe (S.vatCode locale) (nonEmpty s.defaultVatCode)
            ]
        ]
