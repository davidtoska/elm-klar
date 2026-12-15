module Page.Gallery.Basics exposing (Model, Msg, init, subscriptions, update, view)

{-| Gallery page: buttons, menus, badges and tags, alerts, loading, empty and
error states, text fields and checkboxes.
-}

import Browser.Dom as Dom
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Checkbox as Checkbox
import Klar.EmptyState as EmptyState
import Klar.ErrorState as ErrorState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Menubar as Menubar
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Search as Search
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Skeleton as Skeleton
import Klar.Spinner as Spinner
import Klar.Tag as Tag
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme exposing (Size(..), Tone(..))
import Klar.Validate as Validate
import Process
import Showcase.Config as Config
import Showcase.Doc as Doc
import Showcase.Fixture.Types as Types
import Showcase.Options as Options
import Showcase.Sample as Sample
import Task
import Time
import View.Labels as Labels



-- MODEL


type alias Model =
    { clicks : Int
    , saving : Bool
    , menus : Dict String Menu.State
    , menubar : Menubar.State
    , lastAction : String
    , showArchived : Bool
    , density : String
    , tags : List Types.Warehouse
    , alertDismissed : Bool
    , alertRetries : Int
    , orders : Remote (List Types.Order)
    , scenario : Scenario
    , attempt : Int
    , ticket : Int
    , productSearch : String
    , retried : Maybe Remote.Kind
    , owner : String
    , email : String
    , search : String
    , amount : String
    , comment : String
    , sized : String
    , notify : Bool
    , terms : Bool
    , options : List Bool
    }


{-| What the pretend server does when the orders are asked for.
-}
type Scenario
    = Works
    | FailsOnce
    | FailsAlways
    | NoOrders
    | Refreshing
    | Old


type Msg
    = NoOp
    | Clicked
    | SaveClicked
    | Saved
    | MenuMsg String Menu.Msg
    | MenubarMsg Menubar.Msg
    | Picked String
    | ArchivedShown Bool
    | DensityChosen String
    | TagRemoved String
    | TagsReset
    | DismissAlert
    | RestoreAlert
    | AlertRetried
    | Requested Scenario
    | Retried
    | Responded Int (Result Remote.Problem (List Types.Order))
    | ProductSearchChanged String
    | ProductSearchCleared
    | KindRetried Remote.Kind
    | OwnerChanged String
    | EmailChanged String
    | SearchChanged String
    | AmountChanged String
    | CommentChanged String
    | SizedChanged String
    | NotifyChanged Bool
    | TermsChanged Bool
    | OptionChanged Int Bool
    | AllOptionsChanged Bool


init : ( Model, Cmd Msg )
init =
    ( { clicks = 0
      , saving = False
      , menus = Dict.empty
      , menubar = Menubar.init "gallery-menubar"
      , lastAction = "No action picked yet"
      , showArchived = False
      , density = "Normal"
      , tags = initialTags
      , alertDismissed = False
      , alertRetries = 0
      , orders = Remote.Loading
      , scenario = Works
      , attempt = 1
      , ticket = 1
      , productSearch = "forklift"
      , retried = Nothing
      , owner = ""
      , email = "ada@"
      , search = ""
      , amount = "1250"
      , comment = ""
      , sized = ""
      , notify = True
      , terms = False
      , options = [ True, False, True ]
      }
    , respond 1 Works 1
    )


initialTags : List Types.Warehouse
initialTags =
    List.take 4 Sample.warehouses


{-| The warehouses behind the "select all" example.
-}
optionWarehouses : List Types.Warehouse
optionWarehouses =
    List.take 3 Sample.warehouses



-- DOM IDS


tagRemoveId : Types.Warehouse -> String
tagRemoveId warehouse =
    "basics-tag-remove-" ++ String.toLower (Types.warehouseIdText warehouse.id)


tagsResetId : String
tagsResetId =
    "basics-tags-reset"


alertRestoreId : String
alertRestoreId =
    "basics-alert-restore"


productSearchId : String
productSearchId =
    "basics-product-search"


actionsMenuId : String
actionsMenuId =
    "basics-menu-actions"


newMenuId : String
newMenuId =
    "basics-menu-new"


kebabMenuId : String
kebabMenuId =
    "basics-menu-kebab"


longMenuId : String
longMenuId =
    "basics-menu-long"


viewMenuId : String
viewMenuId =
    "basics-menu-view"


rowMenuId : Types.Order -> String
rowMenuId order =
    "basics-menu-row-" ++ Types.orderIdText order.id



-- UPDATE


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none )

        Clicked ->
            ( { model | clicks = model.clicks + 1 }, Cmd.none )

        SaveClicked ->
            -- a pretend request: the button ignores clicks until it is done
            ( { model | saving = True }, Process.sleep 1500 |> Task.perform (\_ -> Saved) )

        Saved ->
            ( { model | saving = False }, Cmd.none )

        MenubarMsg inner ->
            let
                ( menubar, cmd ) =
                    Menubar.update inner model.menubar
            in
            ( { model | menubar = menubar }, Cmd.map MenubarMsg cmd )

        MenuMsg id inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner (menuState id model)
            in
            ( { model | menus = Dict.insert id menu model.menus }, Cmd.map (MenuMsg id) cmd )

        Picked what ->
            ( { model | lastAction = "Picked: " ++ what }, Cmd.none )

        ArchivedShown on ->
            ( { model | showArchived = on }, Cmd.none )

        DensityChosen name ->
            ( { model | density = name }, Cmd.none )

        TagRemoved id ->
            let
                removed =
                    List.filter (\warehouse -> Types.warehouseIdText warehouse.id == id) model.tags

                -- The tag that was removed took the keyboard focus with it: the
                -- next tag gets it (or the one before, or the button that brings
                -- the tags back).
                target =
                    case removed of
                        warehouse :: _ ->
                            Tag.nextFocus { removed = warehouse, tags = model.tags, toId = tagRemoveId, otherwise = tagsResetId }

                        [] ->
                            tagsResetId
            in
            ( { model | tags = List.filter (\warehouse -> Types.warehouseIdText warehouse.id /= id) model.tags }, focus target )

        TagsReset ->
            ( { model | tags = initialTags }
            , case initialTags of
                first :: _ ->
                    focus (tagRemoveId first)

                [] ->
                    Cmd.none
            )

        DismissAlert ->
            -- The × that was pressed is gone: the button that brings the
            -- message back gets the focus.
            ( { model | alertDismissed = True }, focus alertRestoreId )

        RestoreAlert ->
            ( { model | alertDismissed = False }, Cmd.none )

        AlertRetried ->
            ( { model | alertRetries = model.alertRetries + 1 }, Cmd.none )

        Requested scenario ->
            request scenario 1 model

        Retried ->
            request model.scenario (model.attempt + 1) model

        Responded ticket result ->
            -- An answer to a request that has been replaced counts for nothing.
            if ticket == model.ticket then
                case ( model.scenario, result ) of
                    ( Old, Err _ ) ->
                        -- the retry of old data fails again: the data stays, with the failure
                        ( { model | orders = oldOrders }, Cmd.none )

                    _ ->
                        ( { model | orders = Remote.settle model.orders result }, Cmd.none )

            else
                ( model, Cmd.none )

        ProductSearchChanged value ->
            ( { model | productSearch = value }, Cmd.none )

        ProductSearchCleared ->
            -- The button that was pressed is gone: the search field gets the focus.
            ( { model | productSearch = "" }, focus productSearchId )

        KindRetried kind ->
            ( { model | retried = Just kind }, Cmd.none )

        OwnerChanged value ->
            ( { model | owner = value }, Cmd.none )

        EmailChanged value ->
            ( { model | email = value }, Cmd.none )

        SearchChanged value ->
            ( { model | search = value }, Cmd.none )

        AmountChanged value ->
            ( { model | amount = value }, Cmd.none )

        CommentChanged value ->
            ( { model | comment = value }, Cmd.none )

        SizedChanged value ->
            ( { model | sized = value }, Cmd.none )

        NotifyChanged value ->
            ( { model | notify = value }, Cmd.none )

        TermsChanged value ->
            ( { model | terms = value }, Cmd.none )

        OptionChanged index value ->
            ( { model
                | options =
                    List.indexedMap
                        (\i current ->
                            if i == index then
                                value

                            else
                                current
                        )
                        model.options
              }
            , Cmd.none
            )

        AllOptionsChanged value ->
            ( { model | options = List.map (always value) model.options }, Cmd.none )


focus : String -> Cmd Msg
focus id =
    Task.attempt (\_ -> NoOp) (Dom.focus id)


menuState : String -> Model -> Menu.State
menuState id model =
    Dict.get id model.menus |> Maybe.withDefault (Menu.init id)


{-| Sends a pretend request for the orders. Every request gets a new ticket, and
only the answer to the latest one is used.
-}
request : Scenario -> Int -> Model -> ( Model, Cmd Msg )
request scenario attempt model =
    let
        ticket =
            model.ticket + 1
    in
    case scenario of
        Refreshing ->
            -- a new copy is on its way and never arrives: the state stays to be looked at
            ( { model | orders = Remote.refresh (Remote.Loaded (List.take 5 Sample.orders)), scenario = scenario, attempt = attempt, ticket = ticket }, Cmd.none )

        Old ->
            if attempt > 1 then
                -- Try again: refreshing, and the failure comes back
                ( { model | orders = Remote.refresh oldOrders, scenario = scenario, attempt = attempt, ticket = ticket }
                , respond ticket scenario attempt
                )

            else
                ( { model | orders = oldOrders, scenario = scenario, attempt = attempt, ticket = ticket }, Cmd.none )

        _ ->
            ( { model | orders = Remote.Loading, scenario = scenario, attempt = attempt, ticket = ticket }
            , respond ticket scenario attempt
            )


{-| Orders that are on the screen although the last refresh failed.
-}
oldOrders : Remote (List Types.Order)
oldOrders =
    Remote.refreshWith (Remote.Loaded (List.take 5 Sample.orders)) (Err (failure Remote.network "ERR_NETWORK")) (Time.millisToPosix 0)


respond : Int -> Scenario -> Int -> Cmd Msg
respond ticket scenario attempt =
    Process.sleep 900
        |> Task.perform (\_ -> Responded ticket (backend scenario attempt))


{-| The pretend server: a pure function of what is asked and how many times it
was asked.
-}
backend : Scenario -> Int -> Result Remote.Problem (List Types.Order)
backend scenario attempt =
    case scenario of
        Works ->
            Ok (List.take 5 Sample.orders)

        FailsOnce ->
            if attempt < 2 then
                Err (failure Remote.network "ERR_NETWORK")

            else
                Ok (List.take 5 Sample.orders)

        FailsAlways ->
            Err (failure Remote.server "HTTP 503")

        NoOrders ->
            Ok []

        Refreshing ->
            Ok (List.take 5 Sample.orders)

        Old ->
            Err (failure Remote.network "ERR_NETWORK")


failure : Remote.Kind -> String -> Remote.Problem
failure kind code =
    Remote.problem kind |> Remote.withCode code


subscriptions : Model -> Sub Msg
subscriptions _ =
    Sub.none



-- VIEW


view : Config.Config -> Locale -> Model -> Html Msg
view playground locale model =
    Doc.configuredPage playground
        { title = "Basics"
        , description = "Buttons, menus, badges, messages, loading and error states, and the simplest form fields."
        }
        [ viewButtons playground model
        , viewMenus playground model
        , viewBadges playground locale model
        , viewAlerts playground locale model
        , viewLoading playground
        , viewStates playground locale model
        , viewInputs playground locale model
        ]



-- BUTTONS


viewButtons : Config.Config -> Model -> Html Msg
viewButtons playground model =
    Doc.configuredSection playground
        [ "Button" ]
        "Buttons"
        "Four looks (primary, secondary, ghost and link) and the solid red danger button. Use only one primary button per area. Ghost is for toolbars and tables. Destructive actions exist in every look."
        [ Doc.configuredExample playground
            [ "Button" ]
            { title = "Looks and states"
            , description = Just "Button.disabled takes the button out of the tab order. Button.ariaDisabled dims it the same way but keeps the keyboard focus, for a button that becomes unavailable while the user is on it."
            , code = Just looksCode
            }
            (Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "wrap" Layout.wrap ]))
                [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "primary" Button.primary, Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) ("Primary (" ++ String.fromInt model.clicks ++ ")")
                , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) "Secondary"
                , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "ghost" Button.ghost, Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) "Ghost"
                , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "danger" Button.danger, Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) "Delete"
                , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "link" Button.link, Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) "Link button"
                , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "disabled" (Button.disabled True) ])) "Disabled"
                , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "ariaDisabled" (Button.ariaDisabled True) ])) "Unavailable"
                ]
            )
        , Doc.configuredExample playground
            [ "Button" ]
            { title = "Destructive actions"
            , description = Just "Button.danger on its own (or together with Button.primary) is the solid red button: use it for the confirmation itself. Combined with secondary, ghost or link the button keeps its look and only the text turns red (secondary also gets a red border). The order of the attributes does not matter."
            , code = Just dangerCode
            }
            (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 4) ]))
                [ Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "alignCenter" Layout.alignCenter, Config.keep playground "Layout" "wrap" Layout.wrap ]))
                    [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "danger" Button.danger, Config.keep playground "Button" "icon" (Button.icon Icon.trash), Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) "Delete"
                    , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "secondary" Button.secondary, Config.keep playground "Button" "danger" Button.danger, Config.keep playground "Button" "icon" (Button.icon Icon.trash), Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) "Delete"
                    , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "danger" Button.danger, Config.keep playground "Button" "ghost" Button.ghost, Config.keep playground "Button" "icon" (Button.icon Icon.trash), Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) "Delete"
                    , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "link" Button.link, Config.keep playground "Button" "danger" Button.danger, Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) "Delete"
                    , Button.iconOnly (Options.klarButton playground (List.concat [ Config.keep playground "Button" "ghost" Button.ghost, Config.keep playground "Button" "danger" Button.danger, Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) Icon.trash "Delete"
                    ]
                , Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "alignCenter" Layout.alignCenter, Config.keep playground "Layout" "wrap" Layout.wrap ]))
                    [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "danger" Button.danger, Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) "Small"
                    , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "secondary" Button.secondary, Config.keep playground "Button" "danger" Button.danger, Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) "Small"
                    , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "ghost" Button.ghost, Config.keep playground "Button" "danger" Button.danger, Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) "Small"
                    , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "danger" Button.danger, Config.keep playground "Button" "disabled" (Button.disabled True) ])) "Disabled"
                    , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "secondary" Button.secondary, Config.keep playground "Button" "danger" Button.danger, Config.keep playground "Button" "disabled" (Button.disabled True) ])) "Disabled"
                    , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "ghost" Button.ghost, Config.keep playground "Button" "danger" Button.danger, Config.keep playground "Button" "disabled" (Button.disabled True) ])) "Disabled"
                    , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "secondary" Button.secondary, Config.keep playground "Button" "danger" Button.danger, Config.keep playground "Button" "loading" (Button.loading True) ])) "Deleting ..."
                    ]
                ]
            )
        , Doc.configuredExample playground
            [ "Button" ]
            { title = "Sizes and icons"
            , description = Just "An icon goes before the label, after it (iconRight), or alone: an icon-only button needs a label, which becomes its accessible name and tooltip."
            , code = Just sizesCode
            }
            (Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "alignCenter" Layout.alignCenter, Config.keep playground "Layout" "wrap" Layout.wrap ]))
                [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "icon" (Button.icon Icon.plus), Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) "Small"
                , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "icon" (Button.icon Icon.plus), Config.keep playground "Button" "primary" Button.primary, Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) "New order"
                , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "large" Button.large, Config.keep playground "Button" "icon" (Button.icon Icon.download), Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) "Large"
                , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "iconRight" (Button.iconRight Icon.arrowRight), Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) "Next"
                , Button.iconOnly (Options.klarButton playground (List.concat [ Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) Icon.settings "Settings"
                , Button.iconOnly (Options.klarButton playground (List.concat [ Config.keep playground "Button" "ghost" Button.ghost, Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) Icon.refresh "Reload"
                , Button.iconOnly (Options.klarButton playground (List.concat [ Config.keep playground "Button" "ghost" Button.ghost, Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) Icon.close "Close"
                , Button.iconOnly (Options.klarButton playground (List.concat [ Config.keep playground "Button" "primary" Button.primary, Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) Icon.search "Search"
                ]
            )
        , Doc.configuredExample playground
            [ "Button" ]
            { title = "Loading state"
            , description = Just "A button with loading ignores clicks and shows a spinner instead of its icon. Use it while a request is on its way. Click it to send a pretend request."
            , code = Just loadingButtonCode
            }
            (Options.buttonView playground
                (Options.klarButton playground (List.concat [ Config.keep playground "Button" "primary" Button.primary, Config.keep playground "Button" "icon" (Button.icon Icon.save), Config.keep playground "Button" "loading" (Button.loading model.saving), Config.keep playground "Button" "onClick" (Button.onClick SaveClicked) ]))
                (if model.saving then
                    "Saving ..."

                 else
                    "Save"
                )
            )
        , Doc.configuredExample playground
            [ "Button" ]
            { title = "Links and full width"
            , description = Just "A button with href is a real link, so it can be opened in a new tab, but it keeps the look of a button. Button.block fills its container."
            , code = Just linksCode
            }
            (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 4) ]))
                [ Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "alignCenter" Layout.alignCenter, Config.keep playground "Layout" "wrap" Layout.wrap ]))
                    [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "href" (Button.href (Link.internal "#/components/forms")), Config.keep playground "Button" "iconRight" (Button.iconRight Icon.arrowRight) ])) "Go to Forms"
                    , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "href" (Button.href (Link.internal "#/orders")), Config.keep playground "Button" "newTab" Button.newTab, Config.keep playground "Button" "iconRight" (Button.iconRight Icon.externalLink) ])) "Orders in a new tab"
                    , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "link" Button.link, Config.keep playground "Button" "href" (Button.href (Link.internal "#/products")) ])) "Products"
                    ]
                , Layout.container (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "maxWidth" (Layout.maxWidth 360), Config.keep playground "Layout" "alignStart" Layout.alignStart ]))
                    [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "primary" Button.primary, Config.keep playground "Button" "block" Button.block, Config.keep playground "Button" "onClick" (Button.onClick Clicked) ])) "Place order" ]
                ]
            )
        ]



-- MENUS


viewMenus : Config.Config -> Model -> Html Msg
viewMenus playground model =
    Doc.configuredSection playground
        [ "Menu", "Menubar" ]
        "Menus"
        "Dropdown menus for actions that do not deserve a button of their own. Keyboard: Enter, Space or ArrowDown on the button opens the menu with the first item highlighted (ArrowUp with the last), the arrow keys move the highlight, a letter jumps to the next item that starts with it, Home and End jump to the first and last item, Enter or Space picks an item (Enter follows a Menu.link, a real link that Ctrl or the middle button opens in a new tab), and Escape or Tab closes the menu. The menu opens above everything else and is never clipped by tables or dialogs. The keys on the right of a row (Menu.withShortcut) only show a shortcut, as small caps and as aria-keyshortcuts; the application connects the shortcut itself with Klar.Shortcut. The items under a heading are a group named after it."
        [ Doc.configuredExample playground
            [ "Menu" ]
            { title = "Menus and triggers"
            , description = Just model.lastAction
            , code = Just menuCode
            }
            (Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 4), Config.keep playground "Layout" "alignCenter" Layout.alignCenter, Config.keep playground "Layout" "wrap" Layout.wrap ]))
                [ viewMenu model
                    actionsMenuId
                    (Options.klarMenu playground
                        (List.concat
                            [ Config.keep playground "Menu" "label" (Menu.label "Actions")
                            , Config.keep playground
                                "Menu"
                                "items"
                                (Menu.items
                                    [ Menu.heading "Order"
                                    , Menu.item "Edit" (Picked "Edit") |> Menu.withIcon Icon.edit |> Menu.withShortcut (Shortcut.char 'e')
                                    , Menu.item "Duplicate" (Picked "Duplicate") |> Menu.withIcon Icon.copy |> Menu.withShortcut (Shortcut.mod (Shortcut.char 'd'))
                                    , Menu.item "Export" (Picked "Export") |> Menu.withIcon Icon.download |> Menu.disabledItem
                                    , Menu.separator
                                    , Menu.item "Delete" (Picked "Delete") |> Menu.withIcon Icon.trash |> Menu.danger
                                    ]
                                )
                            ]
                        )
                    )
                , viewMenu model
                    newMenuId
                    (Options.klarMenu playground
                        (List.concat
                            [ Config.keep playground "Menu" "label" (Menu.label "New")
                            , Config.keep playground "Menu" "trigger" (Menu.trigger (Options.klarButton playground (List.concat [ Config.keep playground "Button" "primary" Button.primary, Config.keep playground "Button" "icon" (Button.icon Icon.plus) ])))
                            , Config.keep playground
                                "Menu"
                                "items"
                                (Menu.items
                                    [ Menu.item "Order" (Picked "New order") |> Menu.withIcon Icon.fileText
                                    , Menu.item "Customer" (Picked "New customer") |> Menu.withIcon Icon.building
                                    , Menu.item "Product" (Picked "New product") |> Menu.withIcon Icon.tag
                                    ]
                                )
                            ]
                        )
                    )
                , viewMenu model
                    kebabMenuId
                    (Options.klarMenu playground
                        (List.concat
                            [ Config.keep playground "Menu" "kebab" (Menu.kebab "More actions")
                            , Config.keep playground "Menu" "alignEnd" Menu.alignEnd
                            , Config.keep playground
                                "Menu"
                                "items"
                                (Menu.items
                                    [ Menu.link "Open" (Link.internal "#/components/tables") |> Menu.withIcon Icon.arrowRight
                                    , Menu.item "Archive" (Picked "Archive") |> Menu.withIcon Icon.archive
                                    , Menu.separator
                                    , Menu.link "Download summary"
                                        (Link.download { fileName = "order-10001.txt", mimeType = "text/plain", content = "Order 10001\nCustomer: Nordlys AS\nTotal: 12 400.00\n" })
                                        |> Menu.withIcon Icon.download
                                    , Menu.link "Elm guide" (Link.external "https://guide.elm-lang.org/" |> Maybe.withDefault (Link.internal "/"))
                                        |> Menu.withIcon Icon.fileText
                                    ]
                                )
                            ]
                        )
                    )
                ]
            )
        , Doc.configuredExample playground
            [ "Menu" ]
            { title = "Check items, choices and submenus"
            , description =
                Just
                    (String.join " "
                        [ "Archived orders are"
                        , if model.showArchived then
                            "shown;"

                          else
                            "hidden;"
                        , "density:"
                        , model.density ++ "."
                        , "Menu.checkItem is on or off, Menu.radioItem is one of the choices under a heading, Menu.submenu opens beside its row: ArrowRight, Enter or Space opens it, ArrowLeft or Escape closes it alone."
                        , model.lastAction
                        ]
                    )
            , code = Just viewMenuCode
            }
            (viewMenu model
                viewMenuId
                (Options.klarMenu playground
                    (List.concat
                        [ Config.keep playground "Menu" "label" (Menu.label "View")
                        , Config.keep playground
                            "Menu"
                            "items"
                            (Menu.items
                                ([ Menu.checkItem "Show archived orders" model.showArchived (ArchivedShown (not model.showArchived))
                                 , Menu.heading "Density"
                                 ]
                                    ++ List.map (\name -> Menu.radioItem name (model.density == name) (DensityChosen name)) [ "Compact", "Normal", "Spacious" ]
                                    ++ [ Menu.separator
                                       , Menu.submenu "Export"
                                            [ Menu.item "CSV" (Picked "Export as CSV")
                                            , Menu.item "Excel" (Picked "Export as Excel")
                                            , Menu.submenu "Other formats"
                                                [ Menu.item "PDF" (Picked "Export as PDF")
                                                , Menu.item "JSON" (Picked "Export as JSON")
                                                ]
                                            ]
                                            |> Menu.withIcon Icon.download
                                       , Menu.submenu "Move to warehouse"
                                            (List.map (\name -> Menu.item name (Picked ("Move to " ++ name))) [ "Oslo", "Bergen", "Trondheim" ])
                                       , Menu.submenu "Archive" [ Menu.item "Now" (Picked "Archive now") ] |> Menu.disabledItem
                                       ]
                                )
                            )
                        ]
                    )
                )
            )
        , Doc.configuredExample playground
            [ "Menubar" ]
            { title = "A menubar"
            , description = Just ("A row of menus, as at the top of an editor. Tab reaches the bar once; the arrows to the left and right move between the names, the arrow down, Enter or Space open a menu, and in an open menu the arrows to the left and right open the menu beside it (the arrow to the right opens a submenu where there is one). Escape closes the menu and puts focus back on its name. With a menu open, the mouse resting on another name opens that one. " ++ model.lastAction)
            , code = Just menubarCode
            }
            (Menubar.view MenubarMsg
                (Options.klarMenubar playground
                    (List.concat
                        [ Config.keep playground "Menubar" "ariaLabel" (Menubar.ariaLabel "Order editor")
                        , [ Menubar.menus
                                [ Menubar.menu "File"
                                    [ Menu.item "New order" (Picked "New order") |> Menu.withShortcut (Shortcut.mod (Shortcut.char 'n'))
                                    , Menu.item "Duplicate" (Picked "Duplicate")
                                    , Menu.separator
                                    , Menu.submenu "Export"
                                        [ Menu.item "CSV" (Picked "Export as CSV")
                                        , Menu.item "Excel" (Picked "Export as Excel")
                                        ]
                                    , Menu.separator
                                    , Menu.item "Delete" (Picked "Delete") |> Menu.danger
                                    ]
                                , Menubar.menu "Edit"
                                    [ Menu.item "Undo" (Picked "Undo") |> Menu.withShortcut (Shortcut.mod (Shortcut.char 'z'))
                                    , Menu.item "Redo" (Picked "Redo")
                                    , Menu.separator
                                    , Menu.item "Select all lines" (Picked "Select all lines")
                                    ]
                                , Menubar.menu "View"
                                    (Menu.checkItem "Show archived orders" model.showArchived (ArchivedShown (not model.showArchived))
                                        :: Menu.heading "Density"
                                        :: List.map (\name -> Menu.radioItem name (model.density == name) (DensityChosen name)) [ "Compact", "Normal", "Spacious" ]
                                    )
                                , Menubar.menu "Help" [ Menu.item "Keyboard shortcuts" (Picked "Keyboard shortcuts") ]
                                ]
                          ]
                        ]
                    )
                )
                model.menubar
            )
        , Doc.configuredExample playground
            [ "Menu" ]
            { title = "A long menu scrolls"
            , description = Just ("A menu is never taller than about 26 rem (or the window): the rest scrolls. Home and End jump to the first and last item. " ++ model.lastAction)
            , code = Just longMenuCode
            }
            (viewMenu model
                longMenuId
                (Options.klarMenu playground
                    (List.concat
                        [ Config.keep playground "Menu" "label" (Menu.label "Open customer")
                        , Config.keep playground
                            "Menu"
                            "items"
                            (Menu.items
                                (List.map
                                    (\customer -> Menu.item customer (Picked customer) |> Menu.withIcon Icon.building)
                                    (List.take 40 Sample.customers)
                                )
                            )
                        ]
                    )
                )
            )
        , Doc.configuredExample playground
            [ "Menu" ]
            { title = "Row actions in a scrolling list"
            , description = Just ("The list scrolls, but the menu is not clipped by it: it opens over the edge of the list and, where the browser supports CSS anchor positioning, flips above its button when there is no room below. Cancel is disabled for orders that have shipped. " ++ model.lastAction)
            , code = Just rowMenuCode
            }
            (Card.view (Options.klarCard playground (List.concat [ Config.keep playground "Card" "flush" Card.flush ]))
                [ Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 0), Config.keep playground "Layout" "maxHeight" (Layout.maxHeight 168) ]))
                    (List.intersperse Layout.divider (List.map (viewRowWithMenu playground model) (List.take 8 Sample.orders)))
                ]
            )
        ]


viewMenu : Model -> String -> List (Menu.Attribute Msg) -> Html Msg
viewMenu model id attributes =
    Menu.view (MenuMsg id) attributes (menuState id model)


viewRowWithMenu : Config.Config -> Model -> Types.Order -> Html Msg
viewRowWithMenu playground model order =
    Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3), Config.keep playground "Layout" "padding" (Layout.padding 2) ]))
        [ Text.mono (Types.orderIdText order.id)
        , Text.text order.customer
        , Layout.spacer
        , Labels.statusBadge order.status
        , viewMenu model
            (rowMenuId order)
            (Options.klarMenu playground
                (List.concat
                    [ Config.keep playground "Menu" "kebab" (Menu.kebab ("Actions for " ++ Types.orderIdText order.id))
                    , Config.keep playground "Menu" "alignEnd" Menu.alignEnd
                    , Config.keep playground "Menu" "items" (Menu.items (rowMenuItems order))
                    ]
                )
            )
        ]


rowMenuItems : Types.Order -> List (Menu.Item Msg)
rowMenuItems order =
    let
        cancellable =
            List.member Types.Cancelled (Types.allowedNextStatuses order.status)

        cancel =
            Menu.item "Cancel order" (Picked ("Cancel " ++ Types.orderIdText order.id))
                |> Menu.withIcon Icon.ban
                |> Menu.danger
    in
    [ Menu.item "Open" (Picked ("Open " ++ Types.orderIdText order.id)) |> Menu.withIcon Icon.externalLink
    , Menu.item "Duplicate" (Picked ("Duplicate " ++ Types.orderIdText order.id)) |> Menu.withIcon Icon.copy
    , Menu.separator
    , if cancellable then
        cancel

      else
        Menu.disabledItem cancel
    ]



-- BADGES AND TAGS


viewBadges : Config.Config -> Locale -> Model -> Html Msg
viewBadges playground locale model =
    Doc.configuredSection playground
        [ "Badge", "Tag" ]
        "Badges and tags"
        "Small labels for state. Use the tone for meaning, not decoration. A badge (Badge) shows a state; a tag (Tag) is something the user has chosen and can take away. Keyboard: Tab to the × on a tag, Enter or Space removes it."
        [ Doc.configuredExample playground
            [ "Badge" ]
            { title = "Badges"
            , description = Just "A badge shows a state the user reads but does not change. The color is not announced by screen readers, so put the meaning in the text. Counts above 99 show as 99+ (the tooltip and screen readers get the exact number), a count is written in the locale (1,280 or 1 280), and a count of zero shows nothing. A solid warning is dark amber, so its white text keeps AA contrast."
            , code = Just badgeCode
            }
            (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3) ]))
                [ Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "wrap" Layout.wrap ]))
                    [ Options.badgeView playground [] "Draft"
                    , Options.badgeView playground (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "tone" (Badge.tone Info) ])) "Confirmed"
                    , Options.badgeView playground (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "tone" (Badge.tone Primary) ])) "Shipped"
                    , Options.badgeView playground (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "tone" (Badge.tone Warning) ])) "Picking"
                    , Options.badgeView playground (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "tone" (Badge.tone Success) ])) "Delivered"
                    , Options.badgeView playground (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "tone" (Badge.tone Danger) ])) "Cancelled"
                    ]
                , Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "wrap" Layout.wrap ]))
                    [ Options.badgeView playground (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "tone" (Badge.tone Info), Config.keep playground "Badge" "dot" Badge.dot ])) "With dot"
                    , Options.badgeView playground (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "tone" (Badge.tone Success), Config.keep playground "Badge" "icon" (Badge.icon Icon.check) ])) "With icon"
                    , Badge.count [] 7
                    , Badge.count [] 128
                    , Badge.count (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "tone" (Badge.tone Danger), Config.keep playground "Badge" "size" (Badge.size Small) ])) 3
                    , Badge.count (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "tone" (Badge.tone Neutral), Config.keep playground "Badge" "max" (Badge.max 999) ])) 1280
                    , Badge.count (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "tone" (Badge.tone Neutral), Config.keep playground "Badge" "max" (Badge.max 9999), Config.keep playground "Badge" "settings" (Badge.settings (Settings.withLocale locale Settings.default)) ])) 1280
                    ]
                , Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "wrap" Layout.wrap ]))
                    [ Options.badgeView playground (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "tone" (Badge.tone Primary), Config.keep playground "Badge" "solid" Badge.solid ])) "Solid"
                    , Options.badgeView playground (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "tone" (Badge.tone Success), Config.keep playground "Badge" "solid" Badge.solid ])) "Solid"
                    , Options.badgeView playground (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "tone" (Badge.tone Warning), Config.keep playground "Badge" "solid" Badge.solid ])) "Solid"
                    , Options.badgeView playground (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "tone" (Badge.tone Danger), Config.keep playground "Badge" "solid" Badge.solid ])) "Solid"
                    , Options.badgeView playground (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "tone" (Badge.tone Primary), Config.keep playground "Badge" "outline" Badge.outline ])) "Outline"
                    , Options.badgeView playground (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "tone" (Badge.tone Warning), Config.keep playground "Badge" "outline" Badge.outline ])) "Outline"
                    , Options.badgeView playground (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "size" (Badge.size Small) ])) "Small"
                    , Options.badgeView playground (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "size" (Badge.size Large), Config.keep playground "Badge" "tone" (Badge.tone Info) ])) "Large"
                    ]
                , Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 5), Config.keep playground "Layout" "wrap" Layout.wrap ]))
                    [ Badge.status Success "In stock"
                    , Badge.status Warning "Low stock"
                    , Badge.status Danger "Out of stock"
                    , Badge.status Neutral "Archived"
                    , Badge.status Primary "New"
                    ]
                ]
            )
        , Doc.configuredExample playground
            [ "Tag" ]
            { title = "Tags"
            , description = Just "For example selected filters. The × removes the tag; the text and tooltip of the × come from Tag.settings. When a tag is removed with the keyboard, the focus moves to the next tag: Tag.removeId gives the × an id, and Tag.nextFocus picks the id to focus (the next tag, the one before, or a fallback). Tag.removeLabel names the × when the label is a value, as on the filter chip."
            , code = Just tagCode
            }
            (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3) ]))
                [ Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "wrap" Layout.wrap, Config.keep playground "Layout" "alignCenter" Layout.alignCenter ]))
                    (if List.isEmpty model.tags then
                        [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "link" Button.link, Config.keep playground "Button" "id" (Button.id tagsResetId), Config.keep playground "Button" "onClick" (Button.onClick TagsReset) ])) "Show the tags again" ]

                     else
                        List.map (viewRemovableTag playground locale) model.tags
                    )
                , Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "wrap" Layout.wrap, Config.keep playground "Layout" "alignCenter" Layout.alignCenter ]))
                    [ Options.tagView playground (Options.klarTag playground []) "Draft"
                    , Options.tagView playground (Options.klarTag playground (List.concat [ Config.keep playground "Tag" "tone" (Tag.tone Success), Config.keep playground "Tag" "icon" (Tag.icon Icon.check) ])) "Approved"
                    , Options.tagView playground (Options.klarTag playground (List.concat [ Config.keep playground "Tag" "tone" (Tag.tone Warning) ])) "In review"
                    , Options.tagView playground (Options.klarTag playground (List.concat [ Config.keep playground "Tag" "tone" (Tag.tone Danger) ])) "Rejected"
                    , Options.tagView playground (Options.klarTag playground (List.concat [ Config.keep playground "Tag" "outline" Tag.outline ])) "Outline"
                    , Options.tagView playground (Options.klarTag playground (List.concat [ Config.keep playground "Tag" "size" (Tag.size Small) ])) "Small"
                    , Options.tagView playground (Options.klarTag playground (List.concat [ Config.keep playground "Tag" "size" (Tag.size Large) ])) "Large"
                    , Options.tagView playground (Options.klarTag playground (List.concat [ Config.keep playground "Tag" "settings" (Tag.settings (Settings.withLocale locale Settings.default)), Config.keep playground "Tag" "onRemove" (Tag.onRemove NoOp), Config.keep playground "Tag" "removeLabel" (Tag.removeLabel "Remove filter Amount > 100") ])) "Amount > 100"
                    ]
                ]
            )
        , Doc.configuredExample playground
            [ "Badge", "Tag" ]
            { title = "Long labels"
            , description = Just "A label that does not fit its container is cut with an ellipsis. Labels longer than 12 characters carry the whole text as a tooltip."
            , code = Just longLabelCode
            }
            (Layout.container (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "maxWidth" (Layout.maxWidth 200), Config.keep playground "Layout" "alignStart" Layout.alignStart ]))
                [ Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "alignStart" Layout.alignStart ]))
                    [ Options.badgeView playground (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "tone" (Badge.tone Info) ])) "Awaiting confirmation from the customer"
                    , Options.tagView playground (Options.klarTag playground (List.concat [ Config.keep playground "Tag" "tone" (Tag.tone Primary) ])) "Gothenburg Port, north terminal annex"
                    , Badge.status Warning "Waiting for the supplier to confirm the date"
                    ]
                ]
            )
        ]


viewRemovableTag : Config.Config -> Locale -> Types.Warehouse -> Html Msg
viewRemovableTag playground locale warehouse =
    Options.tagView playground
        (Options.klarTag playground
            (List.concat
                [ Config.keep playground "Tag" "tone" (Tag.tone Primary)
                , Config.keep playground "Tag" "settings" (Tag.settings (Settings.withLocale locale Settings.default))
                , Config.keep playground "Tag" "removeId" (Tag.removeId (tagRemoveId warehouse))
                , Config.keep playground "Tag" "onRemove" (Tag.onRemove (TagRemoved (Types.warehouseIdText warehouse.id)))
                ]
            )
        )
        warehouse.name



-- ALERTS


viewAlerts : Config.Config -> Locale -> Model -> Html Msg
viewAlerts playground locale model =
    Doc.configuredSection playground
        [ "Alert" ]
        "Messages"
        "Alerts and messages in four main tones (info, success, warning and danger), plus neutral and primary. Errors and warnings are announced by screen readers at once."
        [ Doc.configuredExample playground
            [ "Alert" ]
            { title = "Tones"
            , description = Just "Actions go below the message. An alert does not hide itself: onDismiss only sends your message, and your update function stops showing the alert."
            , code = Just alertCode
            }
            (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3) ]))
                [ Options.alertView playground (Options.klarAlert playground (List.concat [ Config.keep playground "Alert" "tone" (Alert.tone Info), Config.keep playground "Alert" "title" (Alert.title "For your information") ])) "Orders in status Draft get an automatic reminder after 14 days."
                , Options.alertView playground (Options.klarAlert playground (List.concat [ Config.keep playground "Alert" "tone" (Alert.tone Success) ])) "The changes were saved."
                , Options.alertView playground (Options.klarAlert playground (List.concat [ Config.keep playground "Alert" "tone" (Alert.tone Warning), Config.keep playground "Alert" "title" (Alert.title "Remember to save") ])) "You have changes that are not saved. They will be lost if you leave the page."
                , Alert.viewWith
                    (Options.klarAlert playground
                        (List.concat
                            [ Config.keep playground "Alert" "tone" (Alert.tone Danger)
                            , Config.keep playground "Alert" "title" (Alert.title "Could not save")
                            , Config.keep playground "Alert" "actions" (Alert.actions [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "onClick" (Button.onClick AlertRetried) ])) "Try again" ])
                            ]
                        )
                    )
                    [ Text.text (failedSaveText model.alertRetries) ]
                , if model.alertDismissed then
                    Layout.row (Options.klarLayout playground [])
                        [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "link" Button.link, Config.keep playground "Button" "id" (Button.id alertRestoreId), Config.keep playground "Button" "onClick" (Button.onClick RestoreAlert) ])) "Show the dismissible message again" ]

                  else
                    Options.alertView playground (Options.klarAlert playground (List.concat [ Config.keep playground "Alert" "tone" (Alert.tone Neutral), Config.keep playground "Alert" "onDismiss" (Alert.onDismiss DismissAlert), Config.keep playground "Alert" "compact" Alert.compact, Config.keep playground "Alert" "settings" (Alert.settings (Settings.withLocale locale Settings.default)) ])) "A compact message that can be dismissed."
                ]
            )
        , Doc.configuredExample playground
            [ "Alert" ]
            { title = "Banner, icon and polite"
            , description = Just "A banner is flat, for the top of a page or a panel. Alert.icon replaces the icon of the tone. Alert.polite makes a warning or an error wait for a pause in the screen reader: use it for notices that appear by themselves, never for the result of an action."
            , code = Just alertExtrasCode
            }
            (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3) ]))
                [ Options.alertView playground (Options.klarAlert playground (List.concat [ Config.keep playground "Alert" "banner" Alert.banner, Config.keep playground "Alert" "tone" (Alert.tone Warning), Config.keep playground "Alert" "title" (Alert.title "Scheduled maintenance") ])) "The warehouse system is read-only on Sunday between 02:00 and 04:00."
                , Options.alertView playground (Options.klarAlert playground (List.concat [ Config.keep playground "Alert" "tone" (Alert.tone Success), Config.keep playground "Alert" "icon" (Alert.icon Icon.send) ])) "Order ORD-10001 was sent to the warehouse."
                , Options.alertView playground (Options.klarAlert playground (List.concat [ Config.keep playground "Alert" "tone" (Alert.tone Danger), Config.keep playground "Alert" "compact" Alert.compact, Config.keep playground "Alert" "polite" Alert.polite ])) "The stock levels could not be refreshed. The last known values are shown."
                ]
            )
        ]


failedSaveText : Int -> String
failedSaveText retries =
    if retries == 0 then
        "The server responded with an error (503). Your changes are not lost."

    else
        "The server still responds with an error (503) after "
            ++ String.fromInt retries
            ++ (if retries == 1 then
                    " retry."

                else
                    " retries."
               )
            ++ " Your changes are not lost."



-- LOADING


viewLoading : Config.Config -> Html Msg
viewLoading playground =
    Doc.configuredSection playground
        [ "Spinner", "Skeleton" ]
        "Loading"
        "Spinner for short waits, skeleton when the shape of the content is known. A skeleton is hidden from screen readers, so the area around it should say that content is on its way."
        [ Doc.configuredExample playground
            [ "Spinner", "Skeleton" ]
            { title = "Spinner and skeleton"
            , description = Nothing
            , code = Just loadingCode
            }
            (Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 220), Config.keep playground "Layout" "gap" (Layout.gap 6) ]))
                [ Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3) ]))
                    [ Spinner.view (Options.klarSpinner playground (List.concat [ Config.keep playground "Spinner" "size" (Spinner.size Small) ]))
                    , Spinner.view []
                    , Spinner.view (Options.klarSpinner playground (List.concat [ Config.keep playground "Spinner" "size" (Spinner.size Large), Config.keep playground "Spinner" "label" (Spinner.label "Loading") ]))
                    ]
                , Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2) ])) [ Skeleton.line 40, Skeleton.lines 3 ]
                , Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3) ]))
                    [ Skeleton.circle 40
                    , Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "grow" Layout.grow ])) [ Skeleton.line 60, Skeleton.line 90 ]
                    ]
                , Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2) ])) [ Skeleton.block 64, Skeleton.lines 2 ]
                ]
            )
        , Doc.configuredExample playground
            [ "Spinner" ]
            { title = "Loading a panel"
            , description = Just "The panel has the height of an empty or error state, so the region keeps its place, and it fades in after 400ms, so a fast answer does not flash. A panel and a labelled spinner stay in the view and are switched with Spinner.loading: their live region stays on the page and only its text comes and goes, which screen readers announce reliably. A panel that a case branch puts in the page is announced unreliably; for a Remote, use RemoteView."
            , code = Just "-- always in the view, next to the orders it waits for\nHtml.div []\n    [ Spinner.panel [ Spinner.loading model.loadingOrders ] \"Loading orders ...\"\n    , viewOrders model.orders\n    ]\n\n-- always in the view; announced each time model.saving turns True\nSpinner.view [ Spinner.label \"Saving order\", Spinner.loading model.saving ]\n"
            }
            (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3) ]))
                [ Spinner.panel [] "Loading orders ..."
                , Spinner.panel (Options.klarSpinner playground (List.concat [ Config.keep playground "Spinner" "compact" Spinner.compact ])) "Loading the stock levels ..."
                ]
            )
        ]



-- EMPTY AND ERROR STATES


viewStates : Config.Config -> Locale -> Model -> Html Msg
viewStates playground locale model =
    Doc.configuredSection playground
        [ "EmptyState", "ErrorState", "Remote", "RemoteView" ]
        "Empty and error states"
        "Every list and every table must be able to show three things in addition to data: that it is empty, that it is loading and that it failed. A failure can be retried when that may help."
        [ Doc.configuredExample playground
            [ "EmptyState", "RemoteView", "Remote" ]
            { title = "Loading, failure and retry"
            , description = Just "Klar.Remote holds the four states of a request: not asked, loading, failed or here. The buttons send a pretend request. After “Network error once” the first attempt fails and Try again succeeds; “Server error” fails every time; “No orders” answers with an empty list. “Refreshing” and “Old data” show the orders with a new copy on its way, or after a failed refresh."
            , code = Just remoteCode
            }
            (viewRemote playground locale model)
        , Doc.configuredExample playground
            [ "EmptyState" ]
            { title = "Empty state"
            , description = Just "Say what is missing and what the user can do about it. Here the action really clears the search."
            , code = Just emptyCode
            }
            (viewProductSearch playground locale model)
        , Doc.configuredExample playground
            [ "EmptyState" ]
            { title = "Compact empty state"
            , description = Just "Less space and a smaller icon, for tables and small panels. Two actions: the first is the main one. Without a title the state says “Nothing to show”."
            , code = Just compactEmptyCode
            }
            (Card.view (Options.klarCard playground [])
                [ EmptyState.view
                    (Options.klarEmptyState playground
                        (List.concat
                            [ Config.keep playground "EmptyState" "compact" EmptyState.compact
                            , Config.keep playground "EmptyState" "icon" (EmptyState.icon Icon.inbox)
                            , Config.keep playground "EmptyState" "title" (EmptyState.title "No orders yet")
                            , Config.keep playground "EmptyState" "description" (EmptyState.description "Orders you create appear here.")
                            , Config.keep playground
                                "EmptyState"
                                "actions"
                                (EmptyState.actions
                                    [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "primary" Button.primary, Config.keep playground "Button" "href" (Button.href (Link.internal "#/orders")) ])) "Open orders"
                                    , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "href" (Button.href (Link.internal "#/orders")) ])) "Import orders"
                                    ]
                                )
                            ]
                        )
                    )
                ]
            )
        , Doc.configuredExample playground
            [ "ErrorState", "Remote" ]
            { title = "Error states"
            , description = Just ("Every Remote.Kind has its own icon and default text. Try again is shown only when it can help; ErrorState.actions gives the other kinds a way forward (Sign in, Back to orders). One click selects the whole code. Nine states on one page are polite (ErrorState.polite), so they do not interrupt a screen reader nine times." ++ retryNote model.retried)
            , code = Just errorCode
            }
            (Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 280), Config.keep playground "Layout" "gap" (Layout.gap 4) ]))
                (List.map
                    (\kind ->
                        ErrorState.view
                            (Options.klarErrorState playground
                                (List.concat
                                    [ Config.keep playground "ErrorState" "compact" ErrorState.compact
                                    , Config.keep playground "ErrorState" "polite" ErrorState.polite
                                    , Config.keep playground "ErrorState" "onRetry" (ErrorState.onRetry (KindRetried kind))
                                    , Config.keep playground "ErrorState" "actions" (ErrorState.actions (wayForward playground kind))
                                    , Config.keep playground "ErrorState" "settings" (ErrorState.settings (Settings.default |> Settings.withLocale locale))
                                    ]
                                )
                            )
                            (Remote.problem kind |> Remote.withCode (kindCode kind))
                    )
                    allKinds
                )
            )
        ]


viewRemote : Config.Config -> Locale -> Model -> Html Msg
viewRemote playground locale model =
    Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 4) ]))
        [ Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "wrap" Layout.wrap ]))
            [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "icon" (Button.icon Icon.refresh), Config.keep playground "Button" "onClick" (Button.onClick (Requested Works)) ])) "Load orders"
            , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "icon" (Button.icon Icon.wifiOff), Config.keep playground "Button" "onClick" (Button.onClick (Requested FailsOnce)) ])) "Network error once"
            , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "icon" (Button.icon Icon.server), Config.keep playground "Button" "onClick" (Button.onClick (Requested FailsAlways)) ])) "Server error"
            , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "icon" (Button.icon Icon.inbox), Config.keep playground "Button" "onClick" (Button.onClick (Requested NoOrders)) ])) "No orders"
            , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "icon" (Button.icon Icon.refresh), Config.keep playground "Button" "onClick" (Button.onClick (Requested Refreshing)) ])) "Refreshing"
            , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "icon" (Button.icon Icon.clock), Config.keep playground "Button" "onClick" (Button.onClick (Requested Old)) ])) "Old data"
            ]
        , Text.caption
            (case model.scenario of
                Works ->
                    "Load orders: loading with a skeleton, then the orders."

                FailsOnce ->
                    "Network error once: the first attempt fails with Try again, and the retry succeeds."

                FailsAlways ->
                    "Server error: every attempt fails, so Try again shows the failure again."

                NoOrders ->
                    "No orders: the answer is an empty list, so the empty state shows."

                Refreshing ->
                    "Refreshing: the orders stay on the screen while a new copy is on its way (Remote.refresh)."

                Old ->
                    "Old data: the last refresh failed, so the orders stay with the time they were loaded and Try again (Remote.refreshWith ... (Err ...)). Try again refreshes, and the failure comes back."
            )
        , Card.view (Options.klarCard playground (List.concat [ Config.keep playground "Card" "flush" Card.flush ]))
            (case model.orders of
                Remote.NotAsked ->
                    [ EmptyState.view (Options.klarEmptyState playground (List.concat [ Config.keep playground "EmptyState" "compact" EmptyState.compact, Config.keep playground "EmptyState" "icon" (EmptyState.icon Icon.database), Config.keep playground "EmptyState" "title" (EmptyState.title "Nothing requested yet") ])) ]

                _ ->
                    -- loading, failure with a retry, empty and the data: no `case` of ours
                    RemoteView.view
                        (Options.klarRemoteView playground
                            (List.concat
                                [ Config.keep playground "RemoteView" "onRetry" (RemoteView.onRetry Retried)
                                , Config.keep playground "RemoteView" "settings" (RemoteView.settings (Settings.withLocale locale Settings.default))
                                , Config.keep playground "RemoteView" "loadingLabel" (RemoteView.loadingLabel "Loading orders")
                                , Config.keep playground
                                    "RemoteView"
                                    "emptyState"
                                    (RemoteView.emptyState
                                        (Options.klarEmptyState playground
                                            (List.concat
                                                [ Config.keep playground "EmptyState" "icon" (EmptyState.icon Icon.inbox)
                                                , Config.keep playground "EmptyState" "title" (EmptyState.title "No orders to show")
                                                , Config.keep playground "EmptyState" "description" (EmptyState.description "There are no orders yet.")
                                                , Config.keep playground "EmptyState" "actions" (EmptyState.actions [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "onClick" (Button.onClick (Requested Works)) ])) "Load orders" ])
                                                ]
                                            )
                                        )
                                    )
                                ]
                            )
                        )
                        model.orders
                        (\orders ->
                            if List.isEmpty orders then
                                []

                            else
                                [ Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 0) ]))
                                    (List.intersperse Layout.divider (List.map (viewOrderRow playground) orders))
                                ]
                        )
            )
        ]


viewOrderRow : Config.Config -> Types.Order -> Html Msg
viewOrderRow playground order =
    Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3), Config.keep playground "Layout" "padding" (Layout.padding 3) ]))
        [ Text.mono (Types.orderIdText order.id)
        , Text.text order.customer
        , Layout.spacer
        , Labels.statusBadge order.status
        ]


viewProductSearch : Config.Config -> Locale -> Model -> Html Msg
viewProductSearch playground locale model =
    let
        hits =
            Search.filter .name model.productSearch Sample.products
    in
    Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 4) ]))
        [ TextInput.view
            (Options.klarTextInput playground
                (List.concat
                    [ Config.keep playground "TextInput" "label" (TextInput.label "Search products")
                    , Config.keep playground "TextInput" "settings" (TextInput.settings (Settings.withLocale locale Settings.default))
                    , Config.keep playground "TextInput" "search" TextInput.search
                    , Config.keep playground "TextInput" "clearable" TextInput.clearable
                    , Config.keep playground "TextInput" "value" (TextInput.value model.productSearch)
                    , Config.keep playground "TextInput" "onInput" (TextInput.onInput ProductSearchChanged)
                    , Config.keep playground "TextInput" "placeholder" (TextInput.placeholder "Search products ...")
                    , Config.keep playground "TextInput" "id" (TextInput.id productSearchId)
                    ]
                )
            )
        , Card.view (Options.klarCard playground (List.concat [ Config.keep playground "Card" "flush" Card.flush ]))
            [ if List.isEmpty hits then
                EmptyState.view
                    (Options.klarEmptyState playground
                        (List.concat
                            [ Config.keep playground "EmptyState" "icon" (EmptyState.icon Icon.search)
                            , Config.keep playground "EmptyState" "title" (EmptyState.title "No matching products")
                            , Config.keep playground "EmptyState" "description" (EmptyState.description ("No product matches “" ++ model.productSearch ++ "”. Try another search, or clear it."))
                            , Config.keep playground "EmptyState" "actions" (EmptyState.actions [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "onClick" (Button.onClick ProductSearchCleared) ])) "Clear search" ])
                            ]
                        )
                    )

              else
                Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 0) ]))
                    (List.intersperse Layout.divider (List.map (viewProductRow playground model.productSearch) (List.take 5 hits)))
            ]
        , Text.muted ("Showing " ++ String.fromInt (min 5 (List.length hits)) ++ " of " ++ Format.int locale (List.length hits) ++ " products")
        ]


viewProductRow : Config.Config -> String -> Types.Product -> Html Msg
viewProductRow playground query product =
    Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3), Config.keep playground "Layout" "padding" (Layout.padding 3) ]))
        [ Text.mono product.sku
        , Html.span [] (Search.highlight query product.name)
        , Layout.spacer
        , Text.muted (String.join " / " product.category)
        ]


{-| A way forward for the kinds that a retry cannot help.
-}
wayForward : Config.Config -> Remote.Kind -> List (Html Msg)
wayForward playground kind =
    if kind == Remote.unauthorized then
        [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "href" (Button.href (Link.internal "#/")) ])) "Sign in" ]

    else if kind == Remote.notFound || kind == Remote.forbidden then
        [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "href" (Button.href (Link.internal "#/orders")) ])) "Back to orders" ]

    else
        []


allKinds : List Remote.Kind
allKinds =
    [ Remote.network
    , Remote.timeout
    , Remote.server
    , Remote.notFound
    , Remote.forbidden
    , Remote.unauthorized
    , Remote.validation
    , Remote.conflict
    , Remote.unknown
    ]


kindInfo : List ( Remote.Kind, { name : String, code : String } )
kindInfo =
    [ ( Remote.network, { name = "Network", code = "ERR_NETWORK" } )
    , ( Remote.timeout, { name = "Timeout", code = "ETIMEDOUT" } )
    , ( Remote.server, { name = "Server", code = "HTTP 503" } )
    , ( Remote.notFound, { name = "NotFound", code = "HTTP 404" } )
    , ( Remote.forbidden, { name = "Forbidden", code = "HTTP 403" } )
    , ( Remote.unauthorized, { name = "Unauthorized", code = "HTTP 401" } )
    , ( Remote.validation, { name = "Validation", code = "HTTP 422" } )
    , ( Remote.conflict, { name = "Conflict", code = "HTTP 409" } )
    , ( Remote.unknown, { name = "Unknown", code = "ERR_UNKNOWN" } )
    ]


kindName : Remote.Kind -> String
kindName kind =
    kindInfo
        |> List.filter (\( k, _ ) -> k == kind)
        |> List.head
        |> Maybe.map (Tuple.second >> .name)
        |> Maybe.withDefault "Unknown"


kindCode : Remote.Kind -> String
kindCode kind =
    kindInfo
        |> List.filter (\( k, _ ) -> k == kind)
        |> List.head
        |> Maybe.map (Tuple.second >> .code)
        |> Maybe.withDefault "ERR_UNKNOWN"


retryNote : Maybe Remote.Kind -> String
retryNote retried =
    case retried of
        Just kind ->
            " You pressed Try again on: " ++ kindName kind ++ "."

        Nothing ->
            ""



-- TEXT FIELDS AND CHECKBOXES


viewInputs : Config.Config -> Locale -> Model -> Html Msg
viewInputs playground locale model =
    let
        allChecked =
            List.all identity model.options

        someChecked =
            List.any identity model.options
    in
    Doc.configuredSection playground
        [ "TextInput", "Checkbox" ]
        "Text fields and checkboxes"
        "The fields are owned by the application (controlled input). The label, the hint and the error message are connected to the field for screen readers."
        [ Doc.configuredExample playground
            [ "TextInput" ]
            { title = "Text fields"
            , description = Just "The email field is checked by a validator on every keystroke: edit the address to make the error go away. The comment has a limit of 60 characters: its counter turns amber near the end and red past it, and a longer paste is kept, not cut. The order number is verbatim: no spell checking or capitals."
            , code = Just textInputCode
            }
            (Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 260), Config.keep playground "Layout" "gap" (Layout.gap 4) ]))
                [ TextInput.view
                    (Options.klarTextInput playground
                        (List.concat
                            [ Config.keep playground "TextInput" "label" (TextInput.label "Owner")
                            , Config.keep playground "TextInput" "required" TextInput.required
                            , Config.keep playground "TextInput" "hint" (TextInput.hint "First and last name")
                            , Config.keep playground "TextInput" "value" (TextInput.value model.owner)
                            , Config.keep playground "TextInput" "onInput" (TextInput.onInput OwnerChanged)
                            , Config.keep playground "TextInput" "placeholder" (TextInput.placeholder "Maya Patel")
                            , Config.keep playground "TextInput" "id" (TextInput.id "basics-owner")
                            ]
                        )
                    )
                , TextInput.view
                    (Options.klarTextInput playground
                        (List.concat
                            [ Config.keep playground "TextInput" "label" (TextInput.label "Customer email")
                            , Config.keep playground "TextInput" "email" TextInput.email
                            , Config.keep playground "TextInput" "prefixIcon" (TextInput.prefixIcon Icon.mail)
                            , Config.keep playground "TextInput" "value" (TextInput.value model.email)
                            , Config.keep playground "TextInput" "onInput" (TextInput.onInput EmailChanged)
                            , Config.keep playground "TextInput" "errorMaybe" (TextInput.errorMaybe (Validate.run locale Validate.email model.email))
                            , Config.keep playground "TextInput" "id" (TextInput.id "basics-email")
                            ]
                        )
                    )
                , TextInput.view
                    (Options.klarTextInput playground
                        (List.concat
                            [ Config.keep playground "TextInput" "label" (TextInput.label "Search")
                            , Config.keep playground "TextInput" "settings" (TextInput.settings (Settings.withLocale locale Settings.default))
                            , Config.keep playground "TextInput" "search" TextInput.search
                            , Config.keep playground "TextInput" "clearable" TextInput.clearable
                            , Config.keep playground "TextInput" "value" (TextInput.value model.search)
                            , Config.keep playground "TextInput" "onInput" (TextInput.onInput SearchChanged)
                            , Config.keep playground "TextInput" "placeholder" (TextInput.placeholder "Search orders ...")
                            , Config.keep playground "TextInput" "id" (TextInput.id "basics-search")
                            ]
                        )
                    )
                , TextInput.view
                    (Options.klarTextInput playground
                        (List.concat
                            [ Config.keep playground "TextInput" "label" (TextInput.label "Amount")
                            , Config.keep playground "TextInput" "suffixText" (TextInput.suffixText "EUR")
                            , Config.keep playground "TextInput" "value" (TextInput.value model.amount)
                            , Config.keep playground "TextInput" "onInput" (TextInput.onInput AmountChanged)
                            , Config.keep playground "TextInput" "optionalText" (TextInput.optionalText "(optional)")
                            , Config.keep playground "TextInput" "id" (TextInput.id "basics-amount")
                            ]
                        )
                    )
                , TextInput.view
                    (Options.klarTextInput playground
                        (List.concat
                            [ Config.keep playground "TextInput" "label" (TextInput.label "Comment")
                            , Config.keep playground "TextInput" "maxLength" (TextInput.maxLength 60)
                            , Config.keep playground "TextInput" "value" (TextInput.value model.comment)
                            , Config.keep playground "TextInput" "onInput" (TextInput.onInput CommentChanged)
                            , Config.keep playground "TextInput" "id" (TextInput.id "basics-comment")
                            ]
                        )
                    )
                , TextInput.view
                    (Options.klarTextInput playground
                        (List.concat
                            [ Config.keep playground "TextInput" "label" (TextInput.label "Order number")
                            , Config.keep playground "TextInput" "readOnly" (TextInput.readOnly True)
                            , Config.keep playground "TextInput" "verbatim" TextInput.verbatim
                            , Config.keep playground "TextInput" "value" (TextInput.value "ORD-10001")
                            , Config.keep playground "TextInput" "id" (TextInput.id "basics-readonly")
                            ]
                        )
                    )
                , TextInput.view
                    (Options.klarTextInput playground
                        (List.concat
                            [ Config.keep playground "TextInput" "label" (TextInput.label "Disabled")
                            , Config.keep playground "TextInput" "disabled" (TextInput.disabled True)
                            , Config.keep playground "TextInput" "value" (TextInput.value "Cannot be changed")
                            , Config.keep playground "TextInput" "id" (TextInput.id "basics-disabled")
                            ]
                        )
                    )
                ]
            )
        , Doc.configuredExample playground
            [ "TextInput" ]
            { title = "Sizes"
            , description = Just "Small (26 px), medium (32 px) and large (40 px), the same heights as the buttons. The three fields share one value."
            , code = Just sizedCode
            }
            (Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 220), Config.keep playground "Layout" "gap" (Layout.gap 4) ]))
                (List.map
                    (\( name, fieldSize ) ->
                        TextInput.view
                            (Options.klarTextInput playground
                                (List.concat
                                    [ Config.keep playground "TextInput" "label" (TextInput.label name)
                                    , Config.keep playground "TextInput" "size" (TextInput.size fieldSize)
                                    , Config.keep playground "TextInput" "prefixIcon" (TextInput.prefixIcon Icon.mapPin)
                                    , Config.keep playground "TextInput" "value" (TextInput.value model.sized)
                                    , Config.keep playground "TextInput" "onInput" (TextInput.onInput SizedChanged)
                                    , Config.keep playground "TextInput" "placeholder" (TextInput.placeholder "City")
                                    , Config.keep playground "TextInput" "id" (TextInput.id ("basics-size-" ++ String.toLower name))
                                    ]
                                )
                            )
                    )
                    [ ( "Small", Small ), ( "Medium", Medium ), ( "Large", Large ) ]
                )
            )
        , Doc.configuredExample playground
            [ "Checkbox" ]
            { title = "Checkboxes"
            , description = Just "A tri-state “Select all” with indeterminate: a click on an indeterminate box selects everything."
            , code = Just checkboxCode
            }
            (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3), Config.keep playground "Layout" "alignStart" Layout.alignStart ]))
                [ Checkbox.view
                    (Options.klarCheckbox playground
                        (List.concat
                            [ Config.keep playground "Checkbox" "label" (Checkbox.label "Send email notifications")
                            , Config.keep playground "Checkbox" "hint" (Checkbox.hint "You get an email when an order changes status.")
                            , Config.keep playground "Checkbox" "checked" (Checkbox.checked model.notify)
                            , Config.keep playground "Checkbox" "onCheck" (Checkbox.onCheck NotifyChanged)
                            ]
                        )
                    )
                , Checkbox.view
                    (Options.klarCheckbox playground
                        (List.concat
                            [ Config.keep playground "Checkbox" "label" (Checkbox.label "I accept the terms of delivery")
                            , Config.keep playground "Checkbox" "required" Checkbox.required
                            , Config.keep playground "Checkbox" "checked" (Checkbox.checked model.terms)
                            , Config.keep playground "Checkbox" "onCheck" (Checkbox.onCheck TermsChanged)
                            , Config.keep playground
                                "Checkbox"
                                "errorMaybe"
                                (Checkbox.errorMaybe
                                    (if model.terms then
                                        Nothing

                                     else
                                        Just "You must accept the terms"
                                    )
                                )
                            ]
                        )
                    )
                , Checkbox.view (Options.klarCheckbox playground (List.concat [ Config.keep playground "Checkbox" "label" (Checkbox.label "Disabled"), Config.keep playground "Checkbox" "disabled" (Checkbox.disabled True) ]))
                , Checkbox.view (Options.klarCheckbox playground (List.concat [ Config.keep playground "Checkbox" "label" (Checkbox.label "Disabled and checked"), Config.keep playground "Checkbox" "checked" (Checkbox.checked True), Config.keep playground "Checkbox" "disabled" (Checkbox.disabled True) ]))
                , Checkbox.view (Options.klarCheckbox playground (List.concat [ Config.keep playground "Checkbox" "label" (Checkbox.label "Read only and checked: Tab reaches it, nothing changes it"), Config.keep playground "Checkbox" "checked" (Checkbox.checked True), Config.keep playground "Checkbox" "readOnly" (Checkbox.readOnly True) ]))
                , Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 4), Config.keep playground "Layout" "alignCenter" Layout.alignCenter ]))
                    [ Checkbox.view (Options.klarCheckbox playground (List.concat [ Config.keep playground "Checkbox" "label" (Checkbox.label "Small"), Config.keep playground "Checkbox" "size" (Checkbox.size Small), Config.keep playground "Checkbox" "checked" (Checkbox.checked model.notify), Config.keep playground "Checkbox" "onCheck" (Checkbox.onCheck NotifyChanged) ]))
                    , Checkbox.view (Options.klarCheckbox playground (List.concat [ Config.keep playground "Checkbox" "label" (Checkbox.label "Medium"), Config.keep playground "Checkbox" "checked" (Checkbox.checked model.notify), Config.keep playground "Checkbox" "onCheck" (Checkbox.onCheck NotifyChanged) ]))
                    , Checkbox.view (Options.klarCheckbox playground (List.concat [ Config.keep playground "Checkbox" "label" (Checkbox.label "Large"), Config.keep playground "Checkbox" "size" (Checkbox.size Large), Config.keep playground "Checkbox" "checked" (Checkbox.checked model.notify), Config.keep playground "Checkbox" "onCheck" (Checkbox.onCheck NotifyChanged) ]))
                    ]
                , Layout.divider
                , Checkbox.view
                    (Options.klarCheckbox playground
                        (List.concat
                            [ Config.keep playground "Checkbox" "label" (Checkbox.label "Select all warehouses")
                            , Config.keep playground "Checkbox" "checked" (Checkbox.checked allChecked)
                            , Config.keep playground "Checkbox" "indeterminate" (Checkbox.indeterminate (someChecked && not allChecked))
                            , Config.keep playground "Checkbox" "onCheck" (Checkbox.onCheck AllOptionsChanged)
                            ]
                        )
                    )
                , Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "alignStart" Layout.alignStart ]))
                    (List.indexedMap
                        (\index ( warehouse, checked ) ->
                            Checkbox.view
                                (Options.klarCheckbox playground
                                    (List.concat
                                        [ Config.keep playground "Checkbox" "label" (Checkbox.label warehouse.name)
                                        , Config.keep playground "Checkbox" "checked" (Checkbox.checked checked)
                                        , Config.keep playground "Checkbox" "onCheck" (Checkbox.onCheck (OptionChanged index))
                                        ]
                                    )
                                )
                        )
                        (List.map2 Tuple.pair optionWarehouses model.options)
                    )
                ]
            )
        ]



-- CODE SNIPPETS


looksCode : String
looksCode =
    """Button.view [ Button.primary, Button.onClick Save ] "Save"
Button.view [ Button.onClick Cancel ] "Cancel"
Button.view [ Button.ghost ] "More"
Button.view [ Button.danger ] "Delete"
Button.view [ Button.link ] "Read more"
Button.view [ Button.disabled True ] "Disabled"
Button.view [ Button.ariaDisabled True ] "Unavailable"
"""


dangerCode : String
dangerCode =
    """Button.view [ Button.danger ] "Delete"                    -- solid red
Button.view [ Button.secondary, Button.danger ] "Delete"  -- white, red text and border
Button.view [ Button.ghost, Button.danger ] "Delete"      -- quiet, red text
Button.view [ Button.link, Button.danger ] "Delete"       -- link, red text
Button.iconOnly [ Button.ghost, Button.danger ] Icon.trash "Delete"
"""


sizesCode : String
sizesCode =
    """Button.view [ Button.small, Button.icon Icon.plus ] "Small"
Button.view [ Button.primary, Button.icon Icon.plus ] "New order"
Button.view [ Button.large, Button.icon Icon.download ] "Large"
Button.view [ Button.iconRight Icon.arrowRight ] "Next"
Button.iconOnly [ Button.ghost ] Icon.refresh "Reload"
Button.iconOnly [ Button.primary ] Icon.search "Search"
"""


loadingButtonCode : String
loadingButtonCode =
    """-- view
Button.view [ Button.primary, Button.loading model.saving, Button.onClick Save ] "Save"

-- update: a pretend request
Save ->
    ( { model | saving = True }
    , Process.sleep 1500 |> Task.perform (\\_ -> Saved)
    )

Saved ->
    ( { model | saving = False }, Cmd.none )
"""


linksCode : String
linksCode =
    """Button.view [ Button.href (Link.internal "#/orders"), Button.iconRight Icon.arrowRight ] "Go to orders"
Button.view [ Button.href (Link.internal "#/orders"), Button.newTab, Button.iconRight Icon.externalLink ] "Orders in a new tab"
Button.view [ Button.primary, Button.block ] "Place order"
"""


menuCode : String
menuCode =
    """-- model:   actions : Menu.State   (Menu.init "order-actions")

-- update
MenuMsg inner ->
    let
        ( menu, cmd ) =
            Menu.update inner model.actions
    in
    ( { model | actions = menu }, Cmd.map MenuMsg cmd )

-- view
Menu.view MenuMsg
    [ Menu.label "Actions"
    , Menu.items
        [ Menu.heading "Order"
        , Menu.item "Edit" EditOrder |> Menu.withIcon Icon.edit |> Menu.withShortcut (Shortcut.char 'e')
        , Menu.item "Duplicate" DuplicateOrder |> Menu.withIcon Icon.copy
        , Menu.item "Export" ExportOrder |> Menu.withIcon Icon.download |> Menu.disabledItem
        , Menu.separator
        , Menu.item "Delete" DeleteOrder |> Menu.withIcon Icon.trash |> Menu.danger
        ]
    ]
    model.actions

-- style the button that opens the menu (every menu has a State and a message of its own)
Menu.view CreateMenuMsg
    [ Menu.label "New"
    , Menu.trigger [ Button.primary, Button.icon Icon.plus ]
    , Menu.items [ Menu.item "Order" NewOrder ]
    ]
    model.create

-- an icon-only "more" button, aligned to the right edge of the menu;
-- Menu.link entries are real links (Enter or a click follows them, Ctrl or
-- the middle button opens a new tab), Menu.item entries send a message
Menu.view MoreMenuMsg
    [ Menu.kebab "More actions"
    , Menu.alignEnd
    , Menu.items
        [ Menu.link "Open" (Link.internal ("/orders/" ++ order.id)) |> Menu.withIcon Icon.arrowRight
        , Menu.item "Archive" ArchiveOrder |> Menu.withIcon Icon.archive
        , Menu.separator
        , Menu.link "Download summary" (Link.download { fileName = "order.txt", mimeType = "text/plain", content = summary })
            |> Menu.withIcon Icon.download
        ]
    ]
    model.more
"""


menubarCode : String
menubarCode =
    """-- model:   bar : Menubar.State   (Menubar.init "order-editor")

MenubarMsg inner ->
    let
        ( bar, cmd ) =
            Menubar.update inner model.bar
    in
    ( { model | bar = bar }, Cmd.map MenubarMsg cmd )

Menubar.view MenubarMsg
    [ Menubar.ariaLabel "Order editor"
    , Menubar.menus
        [ Menubar.menu "File"
            [ Menu.item "New order" NewOrder
            , Menu.submenu "Export" [ Menu.item "CSV" (Export Csv), Menu.item "Excel" (Export Excel) ]
            ]
        , Menubar.menu "View"
            [ Menu.checkItem "Show archived orders" model.showArchived (ShowArchived (not model.showArchived)) ]
        ]
    ]
    model.bar
"""


viewMenuCode : String
viewMenuCode =
    """Menu.view ViewMenuMsg
    [ Menu.label "View"
    , Menu.items
        ([ Menu.checkItem "Show archived orders" model.showArchived (ShowArchived (not model.showArchived))
         , Menu.heading "Density"
         ]
            ++ List.map (\\d -> Menu.radioItem (densityName d) (model.density == d) (DensityChosen d)) [ Compact, Normal, Spacious ]
            ++ [ Menu.separator
               , Menu.submenu "Export"
                    [ Menu.item "CSV" (Export Csv)
                    , Menu.item "Excel" (Export Excel)
                    , Menu.submenu "Other formats" [ Menu.item "PDF" (Export Pdf) ]
                    ]
               , Menu.submenu "Move to warehouse" (List.map moveTo model.warehouses)
               ]
        )
    ]
    model.viewMenu
"""


longMenuCode : String
longMenuCode =
    """-- wired like the menu above: customerMenu : Menu.State, and a CustomerMenuMsg
Menu.view CustomerMenuMsg
    [ Menu.label "Open customer"
    , Menu.items
        (List.map
            (\\customer -> Menu.item customer (OpenCustomer customer) |> Menu.withIcon Icon.building)
            customers
        )
    ]
    model.customerMenu
"""


rowMenuCode : String
rowMenuCode =
    """-- model:   rowMenus : Dict OrderId Menu.State   (one menu per row, each with an id of its own)

menuOf : OrderId -> Model -> Menu.State
menuOf id model =
    Dict.get id model.rowMenus |> Maybe.withDefault (Menu.init ("row-" ++ id))

-- update
RowMenuMsg id inner ->
    let
        ( menu, cmd ) =
            Menu.update inner (menuOf id model)
    in
    ( { model | rowMenus = Dict.insert id menu model.rowMenus }
    , Cmd.map (RowMenuMsg id) cmd
    )

-- view: the list scrolls, the menus are not clipped by it
Layout.stack [ Layout.maxHeight 168 ] (List.map (viewRow model) orders)

viewRow model order =
    Layout.row [ Layout.gap 3 ]
        [ Text.mono order.id
        , Layout.spacer
        , Menu.view (RowMenuMsg order.id)
            [ Menu.kebab ("Actions for " ++ order.id)
            , Menu.alignEnd
            , Menu.items
                [ Menu.item "Open" (OpenOrder order.id)
                , Menu.item "Cancel order" (CancelOrder order.id)
                    |> Menu.danger
                    |> (if canCancel order then identity else Menu.disabledItem)
                ]
            ]
            (menuOf order.id model)
        ]
"""


badgeCode : String
badgeCode =
    """Badge.view [] "Draft"
Badge.view [ Badge.tone Success ] "Delivered"
Badge.view [ Badge.tone Info, Badge.dot ] "With dot"
Badge.view [ Badge.tone Success, Badge.icon Icon.check ] "With icon"
Badge.view [ Badge.tone Primary, Badge.solid ] "Solid"
Badge.view [ Badge.tone Warning, Badge.outline ] "Outline"
Badge.view [ Badge.size Large ] "Large"
Badge.status Danger "Out of stock"
Badge.count [] 128 -- shows 99+, screen readers hear 128
Badge.count [ Badge.tone Danger, Badge.size Small ] 3
Badge.count [ Badge.max 999 ] 1280 -- shows 999+
Badge.count [ Badge.max 9999, Badge.settings (Settings.withLocale Locale.nb Settings.default) ] 1280 -- shows 1 280
"""


tagCode : String
tagCode =
    """Tag.view [ Tag.tone Primary, Tag.removeId "tag-rtm", Tag.onRemove (WarehouseRemoved "RTM") ] "Rotterdam Hub"
Tag.view [ Tag.tone Success, Tag.icon Icon.check ] "Approved"
Tag.view [ Tag.outline ] "Outline"

Tag.view [ Tag.onRemove (FilterRemoved "amount"), Tag.removeLabel "Remove filter Amount > 100" ] "Amount > 100"

-- update: the removed tag took the focus with it, so give it to the next tag
WarehouseRemoved warehouse ->
    ( { model | warehouses = List.filter (\\w -> w /= warehouse) model.warehouses }
    , Klar.focus
        (Tag.nextFocus
            { removed = warehouse
            , tags = model.warehouses
            , toId = removeIdOf
            , otherwise = "show-tags-again"
            }
        )
        NoOp
    )
"""


longLabelCode : String
longLabelCode =
    """Layout.container [ Layout.maxWidth 200, Layout.alignStart ]
    [ Badge.view [ Badge.tone Info ] "Awaiting confirmation from the customer"
    , Tag.view [ Tag.tone Primary ] "Gothenburg Port, north terminal annex"
    , Badge.status Warning "Waiting for the supplier to confirm the date"
    ]
"""


alertCode : String
alertCode =
    """Alert.view [ Alert.tone Warning, Alert.title "Remember to save" ] "You have changes that are not saved."

Alert.viewWith
    [ Alert.tone Danger
    , Alert.title "Could not save"
    , Alert.actions [ Button.view [ Button.small, Button.onClick Retry ] "Try again" ]
    ]
    [ Text.text "The server responded with an error (503)." ]

-- the alert does not hide itself: stop showing it when your message arrives
Alert.view [ Alert.onDismiss Dismissed, Alert.compact ] "A message that can be dismissed."
"""


alertExtrasCode : String
alertExtrasCode =
    """Alert.view [ Alert.banner, Alert.tone Warning, Alert.title "Scheduled maintenance" ] "The warehouse system is read-only on Sunday."
Alert.view [ Alert.tone Success, Alert.icon Icon.send ] "Order ORD-10001 was sent to the warehouse."
Alert.view [ Alert.tone Danger, Alert.compact, Alert.polite ] "The stock levels could not be refreshed."
"""


loadingCode : String
loadingCode =
    """Spinner.view [ Spinner.size Small ]
Spinner.view [ Spinner.size Large, Spinner.label "Loading" ]
Skeleton.line 40
Skeleton.lines 3
Skeleton.circle 40
Skeleton.block 64
"""


remoteCode : String
remoteCode =
    """-- model:   orders : Remote (List Order)

-- loading, failure with a retry, empty, refreshing and old data: no `case` of ours
RemoteView.view
    [ RemoteView.onRetry Retry
    , RemoteView.loadingLabel "Loading orders"
    , RemoteView.emptyState [ EmptyState.title "No orders to show" ]
    ]
    model.orders
    (\\orders ->
        if List.isEmpty orders then
            []

        else
            [ viewOrders orders ]
    )

-- update: a ticket makes the answer to an old request count for nothing
Retry ->
    ( { model | orders = Remote.Loading, ticket = model.ticket + 1 }
    , fetchOrders (model.ticket + 1)
    )

Fetched ticket result ->
    if ticket == model.ticket then
        ( { model | orders = Remote.fromResult result }, Cmd.none )

    else
        ( model, Cmd.none )
"""


emptyCode : String
emptyCode =
    """EmptyState.view
    [ EmptyState.icon Icon.search
    , EmptyState.title "No matching products"
    , EmptyState.description "Try another search, or clear it."
    , EmptyState.actions [ Button.view [ Button.onClick ClearSearch ] "Clear search" ]
    ]
"""


compactEmptyCode : String
compactEmptyCode =
    """EmptyState.view
    [ EmptyState.compact
    , EmptyState.title "No orders yet"
    , EmptyState.description "Orders you create appear here."
    , EmptyState.actions
        [ Button.view [ Button.primary, Button.href (Link.internal "#/orders") ] "Open orders"
        , Button.view [ Button.href (Link.internal "#/import") ] "Import orders"
        ]
    ]

-- the main content of a section: the title is a heading
EmptyState.view [ EmptyState.title "No orders yet", EmptyState.headingLevel 2 ]
"""


errorCode : String
errorCode =
    """ErrorState.view [ ErrorState.onRetry Reload ] (Remote.problem Remote.network)

-- inside a table or a small panel, with a technical code
ErrorState.view
    [ ErrorState.compact, ErrorState.onRetry Reload ]
    (Remote.problem Remote.server |> Remote.withCode "HTTP 503")

-- a retry cannot help: give a way forward
ErrorState.view
    [ ErrorState.actions [ Button.view [ Button.href (Link.internal "#/orders") ] "Back to orders" ] ]
    (Remote.problem Remote.notFound)
"""


textInputCode : String
textInputCode =
    """TextInput.view
    [ TextInput.label "Owner"
    , TextInput.required
    , TextInput.hint "First and last name"
    , TextInput.value model.owner
    , TextInput.onInput OwnerChanged
    ]

-- Nothing means no error
TextInput.view
    [ TextInput.label "Customer email"
    , TextInput.email
    , TextInput.prefixIcon Icon.mail
    , TextInput.value model.email
    , TextInput.onInput EmailChanged
    , TextInput.errorMaybe (Validate.run Locale.default Validate.email model.email)
    ]

TextInput.view [ TextInput.label "Search", TextInput.search, TextInput.clearable, TextInput.value model.search, TextInput.onInput SearchChanged ]
TextInput.view [ TextInput.label "Amount", TextInput.suffixText "EUR", TextInput.optionalText "(optional)", TextInput.value model.amount, TextInput.onInput AmountChanged ]
TextInput.view [ TextInput.label "Comment", TextInput.maxLength 60, TextInput.value model.comment, TextInput.onInput CommentChanged ]
TextInput.view [ TextInput.label "Order number", TextInput.readOnly True, TextInput.value "ORD-10001" ]
TextInput.view [ TextInput.label "Disabled", TextInput.disabled True, TextInput.value "Cannot be changed" ]
"""


sizedCode : String
sizedCode =
    """TextInput.view
    [ TextInput.label "Small"
    , TextInput.size Small
    , TextInput.prefixIcon Icon.mapPin
    , TextInput.value model.city
    , TextInput.onInput CityChanged
    ]

TextInput.view [ TextInput.label "Medium", TextInput.value model.city, TextInput.onInput CityChanged ]
TextInput.view [ TextInput.label "Large", TextInput.size Large, TextInput.value model.city, TextInput.onInput CityChanged ]
"""


checkboxCode : String
checkboxCode =
    """Checkbox.view
    [ Checkbox.label "Send email notifications"
    , Checkbox.hint "You get an email when an order changes status."
    , Checkbox.checked model.notify
    , Checkbox.onCheck NotifyChanged
    ]

Checkbox.view
    [ Checkbox.label "I accept the terms of delivery"
    , Checkbox.required
    , Checkbox.checked model.terms
    , Checkbox.onCheck TermsChanged
    , Checkbox.errorMaybe (Validate.errorFor "order-terms" model.errors)
    ]

Checkbox.view [ Checkbox.label "Disabled", Checkbox.disabled True ]

Checkbox.view [ Checkbox.label "Read only", Checkbox.checked True, Checkbox.readOnly True ]

Checkbox.view [ Checkbox.label "Small", Checkbox.size Small, Checkbox.checked model.notify, Checkbox.onCheck NotifyChanged ]

Checkbox.view
    [ Checkbox.label "Select all warehouses"
    , Checkbox.checked allChecked
    , Checkbox.indeterminate (someChecked && not allChecked)
    , Checkbox.onCheck AllChanged
    ]
"""
