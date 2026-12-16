module Page.MyIssues exposing (init, view)

{-| Screen 3: My issues. Three tabs as routes (`/my`, `/my/reported`, `/my/watching`), each the issue
list with one part of its filter fixed (assigned to me, reported by me, watched by me) and its own
saved views. The list, the bulk edit and the views are `Page.Issues`; this module is the frame.
-}

import Context exposing (Context, Out)
import Copy.Views as Text
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Settings as Settings
import Page.Issues as Issues
import Page.Issues.Types as Types
import Route exposing (MyTab(..))


tabs : List MyTab
tabs =
    [ MyAssigned, MyReported, MyWatching ]


init : MyTab -> Context -> ( Types.Model, Cmd Types.Msg, List Out )
init tab =
    Issues.initFor (Types.MineIssues tab)


view : MyTab -> Context -> Types.Model -> Html Types.Msg
view current ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Issues.viewWith
        { title = Text.myIssues l
        , subtitle = Text.myHint l (Route.myCode current)
        , above = tabRow ctx current
        }
        ctx
        model


{-| The tabs are addresses, so Back, a reload and a link keep the tab.
-}
tabRow : Context -> MyTab -> Html msg
tabRow ctx current =
    let
        l =
            Settings.locale ctx.settings

        one tab =
            Button.view
                ([ Button.href (Link.internal (Route.href (Route.MyRoute tab)))
                 , Button.id ("my-tab-" ++ Route.myCode tab)
                 , Button.settings ctx.settings
                 ]
                    ++ (if tab == current then
                            [ Button.primary ]

                        else
                            [ Button.ghost ]
                       )
                )
                (Text.myTab l (Route.myCode tab))
    in
    Html.nav [ Attr.attribute "aria-label" (Text.myTabs l) ]
        [ Layout.row [ Layout.gap 2 ] (List.map one tabs) ]
