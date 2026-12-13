module Page.Blocks.ReportHeader exposing (Model, Msg, init, update, view)

{-| The top of a record page: who is signed in with an account menu, then a page
header with breadcrumbs, a status badge, facts about the record and its actions.
In an application with `Klar.AppShell`, give the account part to
`AppShell.userName` and `AppShell.userMenu` instead.
-}

import Html exposing (Html)
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Breadcrumbs as Breadcrumbs
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Menu as Menu
import Klar.PageHeader as PageHeader
import Klar.Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme exposing (Tone(..))


type alias Model =
    { published : Bool
    , accountMenu : Menu.State
    , moreMenu : Menu.State
    }


init : Model
init =
    { published = False
    , accountMenu = Menu.init "report-account-menu"
    , moreMenu = Menu.init "report-more-menu"
    }


type Msg
    = Publish
    | Unpublish
    | AccountMenuMsg Menu.Msg
    | MoreMenuMsg Menu.Msg
    | OpenProfile
    | SignOut
    | Duplicate
    | ExportPdf


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Publish ->
            ( { model | published = True }, Cmd.none )

        Unpublish ->
            ( { model | published = False }, Cmd.none )

        AccountMenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner model.accountMenu
            in
            ( { model | accountMenu = menu }, Cmd.map AccountMenuMsg cmd )

        MoreMenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner model.moreMenu
            in
            ( { model | moreMenu = menu }, Cmd.map MoreMenuMsg cmd )

        -- Navigate or send your requests in these branches.
        OpenProfile ->
            ( model, Cmd.none )

        SignOut ->
            ( model, Cmd.none )

        Duplicate ->
            ( model, Cmd.none )

        ExportPdf ->
            ( model, Cmd.none )


view : Settings -> Model -> Html Msg
view settings model =
    Layout.stack [ Layout.gap 5 ]
        [ Layout.row [ Layout.justifyBetween, Layout.alignCenter ]
            [ Text.strong "Northwind Finance"
            , Layout.row [ Layout.gap 2, Layout.alignCenter ]
                [ Avatar.view [ Avatar.status Avatar.online, Avatar.decorative, Avatar.settings settings ] "Ada Lovelace"
                , Layout.stack [ Layout.gap 0 ] [ Text.strong "Ada Lovelace", Text.muted "Finance lead" ]
                , Menu.view AccountMenuMsg
                    [ Menu.kebab "Account menu"
                    , Menu.alignEnd
                    , Menu.items
                        [ Menu.item "Profile" OpenProfile |> Menu.withIcon Icon.user
                        , Menu.separator
                        , Menu.item "Sign out" SignOut |> Menu.withIcon Icon.logOut
                        ]
                    , Menu.settings settings
                    ]
                    model.accountMenu
                ]
            ]
        , PageHeader.view
            [ PageHeader.headingLevel 3
            , PageHeader.breadcrumbs
                (Breadcrumbs.viewStatic
                    [ Breadcrumbs.items
                        [ Breadcrumbs.link { label = "Reports", href = "#/blocks/report-header" }
                        , Breadcrumbs.text "Q4 revenue"
                        ]
                    , Breadcrumbs.settings settings
                    ]
                )
            , PageHeader.title "Q4 revenue"
            , PageHeader.subtitle "Revenue by region and product line, October to December 2026."
            , PageHeader.badges
                [ if model.published then
                    Badge.view [ Badge.tone Success ] "Published"

                  else
                    Badge.view [ Badge.tone Neutral ] "Draft"
                ]
            , PageHeader.meta
                [ PageHeader.metaItem "Owner" "Ada Lovelace"
                , PageHeader.metaItem "Last changed" "12 Dec 2026"
                ]
            , PageHeader.actions
                [ if model.published then
                    Button.view [ Button.onClick Unpublish ] "Unpublish"

                  else
                    Button.view [ Button.primary, Button.icon Icon.send, Button.onClick Publish ] "Publish"
                , Menu.view MoreMenuMsg
                    [ Menu.kebab "More report actions"
                    , Menu.alignEnd
                    , Menu.items
                        [ Menu.item "Duplicate" Duplicate |> Menu.withIcon Icon.copy
                        , Menu.item "Export as PDF" ExportPdf |> Menu.withIcon Icon.download
                        ]
                    , Menu.settings settings
                    ]
                    model.moreMenu
                ]
            ]
        ]
