module CalendarSettings.Sharing exposing (view)

{-| Who a calendar is shared with, for its owner: the people and their access, and one more by name or
address. The state and the requests are `CalendarSettings`.
-}

import Api exposing (AclRule)
import CalendarSettings.Stop as Stop
import Context exposing (Context)
import Copy.Calendars as Copy
import Gcal
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Theme as Theme


roleOptions : Locale -> List (SegmentedControl.Option String)
roleOptions l =
    [ SegmentedControl.option "freeBusyReader" (Copy.roleFreeBusy l)
    , SegmentedControl.option "reader" (Copy.roleDetails l)
    , SegmentedControl.option "writer" (Copy.roleEdit l)
    , SegmentedControl.option "owner" (Copy.roleOwner l)
    ]


type alias Shown a =
    { a
        | ids : String
        , acl : Remote (List AclRule)
        , shareWith : Select.State String
        , shareRole : String
        , invited : Maybe String
        , problem : Maybe String
        , busy : Bool
    }


type alias Messages msg =
    { retry : msg
    , changeRole : AclRule -> String -> msg
    , stop : Stop.Person -> msg
    , person : Select.Msg String -> msg
    , role : String -> msg
    , share : msg
    }


view : Context -> Messages msg -> Shown a -> Html msg
view ctx to form =
    let
        l =
            Context.locale ctx

        me =
            ctx.user.email

        shared =
            Remote.toMaybe form.acl |> Maybe.withDefault [] |> List.map .email

        candidates =
            ctx.people
                |> List.filter (\p -> p.email /= me && not (List.member p.email shared))
                |> List.map (\p -> Select.option p.email p.name |> Select.withDescription p.email)
    in
    Card.view [ Card.title (Copy.shareWithPeople l), Card.subtitle (Copy.shareHelp l) ]
        [ Layout.stack [ Layout.gap 3 ]
            (RemoteView.view [ RemoteView.settings ctx.settings, RemoteView.onRetry to.retry ]
                form.acl
                (\rules ->
                    [ ListItem.list [ ListItem.ariaLabel (Copy.peopleWithAccess l), ListItem.bordered ]
                        (List.map
                            (\rule ->
                                let
                                    person =
                                        List.filter (\p -> p.email == rule.email) ctx.people |> List.head

                                    label =
                                        Maybe.map .name person |> Maybe.withDefault rule.email
                                in
                                ListItem.view
                                    [ ListItem.leading (Avatar.view [ Avatar.settings ctx.settings, Avatar.size Theme.Small ] label)
                                    , ListItem.secondary rule.email
                                    , ListItem.trailing
                                        (if rule.email == me then
                                            [ Badge.view [ Badge.settings ctx.settings ] (Copy.ownerYou l) ]

                                         else
                                            [ SegmentedControl.view
                                                [ SegmentedControl.settings ctx.settings
                                                , SegmentedControl.options (roleOptions l)
                                                , SegmentedControl.selected (Gcal.accessRoleToString rule.role)
                                                , SegmentedControl.onChange (to.changeRole rule)
                                                , SegmentedControl.label (Copy.accessFor l label)
                                                , SegmentedControl.labelHidden
                                                , SegmentedControl.size Theme.Small
                                                ]
                                            , Button.iconOnly [ Button.ghost, Button.small, Button.id (Stop.buttonId form.ids rule.email), Button.onClick (to.stop { ruleId = rule.id, email = rule.email, name = label }), Button.settings ctx.settings ] Icon.close (Copy.stopSharingWith l label)
                                            ]
                                        )
                                    ]
                                    label
                            )
                            rules
                        )
                    ]
                )
                ++ [ Layout.row [ Layout.gap 3, Layout.alignEnd, Layout.wrap ]
                        [ Html.div [ Attr.style "flex" "1 1 240px" ]
                            [ Select.view to.person
                                [ Select.settings ctx.settings
                                , Select.label (Copy.addPerson l)
                                , Select.options candidates
                                , Select.creatable String.toLower
                                , Select.placeholder (Copy.nameOrEmail l)
                                ]
                                form.shareWith
                            ]
                        , SegmentedControl.view
                            [ SegmentedControl.settings ctx.settings
                            , SegmentedControl.options (List.take 3 (roleOptions l))
                            , SegmentedControl.selected form.shareRole
                            , SegmentedControl.onChange to.role
                            , SegmentedControl.label (Copy.access l)
                            ]
                        , Button.view [ Button.settings ctx.settings, Button.primary, Button.icon Icon.share, Button.onClick to.share, Button.loading form.busy ] (Copy.share l)
                        ]
                   , case ( form.problem, form.invited, form.busy ) of
                        ( Just problem, _, _ ) ->
                            Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ] problem

                        ( Nothing, Just email, False ) ->
                            Alert.view [ Alert.tone Theme.Success, Alert.compact, Alert.polite, Alert.id "share-sent", Alert.settings ctx.settings ] (Copy.invited l email)

                        _ ->
                            Html.text ""
                   ]
            )
        ]
