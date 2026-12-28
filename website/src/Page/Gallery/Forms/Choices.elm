module Page.Gallery.Forms.Choices exposing (Model, Msg, init, sections, update)

{-| The sections of the forms page for choosing: radio buttons and checkbox
groups, switches, segmented controls and sliders.
-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Card as Card
import Klar.Checkbox as Checkbox
import Klar.CheckboxGroup as CheckboxGroup
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Radio as Radio
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings
import Klar.Slider as Slider
import Klar.Switch as Switch
import Klar.Theme exposing (Size(..))
import Page.Gallery.Forms.Common exposing (grid, narrow, readout, stack)
import Process
import Showcase.Config as Config
import Showcase.Doc as Doc
import Showcase.Options as Options
import Task



-- MODEL


{-| The values of the main examples are types of their own, as in an
application: the options carry them and the messages give them back.
-}
type Shipping
    = Standard
    | Express
    | Freight
    | Pickup


type Layout
    = ListLayout
    | GridLayout
    | ColumnsLayout


type Extra
    = GiftWrap
    | PaperInvoice
    | Insurance
    | SameDay


{-| The small examples only need to keep what the user does, so each of their
choices is stored under the DOM id of its control.
-}
type alias Model =
    { shipping : Maybe Shipping
    , layout : Layout
    , extras : List Extra
    , picks : Dict String String
    , checks : Dict String (List String)
    , flags : Dict String Bool
    , levels : Dict String Float
    , committed : Maybe Float
    , ranges : Dict String ( Float, Float )
    , saving : Bool
    , readOnly : Bool
    }


init : Model
init =
    { shipping = Just Standard
    , layout = ListLayout
    , extras = [ GiftWrap ]
    , picks =
        Dict.fromList
            [ ( "radio-long", "a" )
            , ( "seg-period", "week" )
            , ( "seg-owner", "all" )
            , ( "seg-small", "b" )
            , ( "seg-large", "b" )
            , ( "seg-icons", "list" )
            , ( "seg-error", "third" )
            , ( "seg-long", "all" )
            , ( "radio-readonly", "express" )
            , ( "seg-readonly", "month" )
            ]
    , checks =
        Dict.fromList
            [ ( "checks-days", [ "mon", "tue" ] )
            , ( "checks-long", [ "manager" ] )
            , ( "checks-readonly", [ "invoice" ] )
            ]
    , flags =
        Dict.fromList
            [ ( "sw-email", True )
            , ( "sw-large", True )
            , ( "sw-long", True )
            , ( "sw-setting-a", True )
            , ( "sw-setting-c", True )
            , ( "check-readonly", True )
            , ( "sw-readonly", True )
            ]
    , levels =
        Dict.fromList
            [ ( "slider-discount", 35 )
            , ( "slider-urgency", 50 )
            , ( "slider-service", 20 )
            , ( "slider-price", 400 )
            ]
    , committed = Nothing
    , ranges = Dict.fromList [ ( "range-quantity", ( 100, 350 ) ) ]
    , saving = False
    , readOnly = True
    }


pickOf : String -> Model -> Maybe String
pickOf key model =
    Dict.get key model.picks


{-| The choice of a segmented control, which always has one.
-}
segmentOf : String -> Model -> String
segmentOf key model =
    Dict.get key model.picks |> Maybe.withDefault ""


checksOf : String -> Model -> List String
checksOf key model =
    Dict.get key model.checks |> Maybe.withDefault []


flagOf : String -> Model -> Bool
flagOf key model =
    Dict.get key model.flags |> Maybe.withDefault False


levelOf : String -> Model -> Float
levelOf key model =
    Dict.get key model.levels |> Maybe.withDefault 0


rangeOf : String -> Model -> ( Float, Float )
rangeOf key model =
    Dict.get key model.ranges |> Maybe.withDefault ( 0, 100 )



-- UPDATE


type Msg
    = ShippingChanged Shipping
    | LayoutChanged Layout
    | ExtrasChanged (List Extra)
    | PickChanged String String
    | ChecksChanged String (List String)
    | FlagChanged String Bool
    | SavingChecked Bool
    | SavingDone
    | LevelChanged String Float
    | PriceChosen Float
    | RangeChanged String Float Float
    | ReadOnlyChecked Bool


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        ShippingChanged shipping ->
            ( { model | shipping = Just shipping }, Cmd.none )

        LayoutChanged layout ->
            ( { model | layout = layout }, Cmd.none )

        ExtrasChanged extras ->
            ( { model | extras = extras }, Cmd.none )

        PickChanged key value ->
            ( { model | picks = Dict.insert key value model.picks }, Cmd.none )

        ChecksChanged key values ->
            ( { model | checks = Dict.insert key values model.checks }, Cmd.none )

        FlagChanged key value ->
            ( { model | flags = Dict.insert key value model.flags }, Cmd.none )

        SavingChecked value ->
            if value == flagOf "sw-saving" model then
                -- pressed again while the last change is being saved
                ( model, Cmd.none )

            else
                -- the "server" answers after a second
                ( { model | flags = Dict.insert "sw-saving" value model.flags, saving = True }
                , Process.sleep 1200 |> Task.perform (\_ -> SavingDone)
                )

        SavingDone ->
            ( { model | saving = False }, Cmd.none )

        LevelChanged key value ->
            ( { model | levels = Dict.insert key value model.levels }, Cmd.none )

        PriceChosen value ->
            ( { model | levels = Dict.insert "slider-price" value model.levels, committed = Just value }, Cmd.none )

        RangeChanged key low high ->
            ( { model | ranges = Dict.insert key ( low, high ) model.ranges }, Cmd.none )

        ReadOnlyChecked value ->
            ( { model | readOnly = value }, Cmd.none )



-- VIEW


sections : Config.Config -> Locale -> Model -> List (Html Msg)
sections playground lang model =
    [ choices playground lang model
    , switches playground lang model
    , segments playground lang model
    , sliders playground lang model
    ]



-- RADIO AND CHECKBOX GROUPS


shippingName : Shipping -> String
shippingName shipping =
    case shipping of
        Standard ->
            "Standard"

        Express ->
            "Express"

        Freight ->
            "Freight"

        Pickup ->
            "Pick up in store"


extraName : Extra -> String
extraName extra =
    case extra of
        GiftWrap ->
            "Gift wrap"

        PaperInvoice ->
            "Paper invoice"

        Insurance ->
            "Shipping insurance"

        SameDay ->
            "Same-day dispatch"


choices : Config.Config -> Locale -> Model -> Html Msg
choices playground lang model =
    Doc.configuredSection playground
        [ "Radio", "CheckboxGroup" ]
        "Radio buttons and checkbox groups"
        "The radio group is a fieldset with the label as its legend. Tab enters the group, the arrow keys move and choose (the browser's own behavior) and Space chooses the focused option. The checkbox group has Tab between the boxes and Space toggles; \"Select all\" shows a dash when only some are chosen. The values are the application's own types, compared with ==."
        [ Doc.configuredExample playground
            [ "Radio" ]
            { title = "Radio group"
            , description = Just "The values are a type of the application (Standard, Express ...). With a description, a disabled option, a horizontal layout and an error."
            , code = Just """type Shipping = Standard | Express | Freight | Pickup

Radio.view
    [ Radio.label "Shipping method"
    , Radio.id "shipping-method"
    , Radio.options
        [ Radio.option Standard "Standard"
        , Radio.option Express "Express" |> Radio.withDescription "Delivered the next working day."
        , Radio.option Pickup "Pick up in store" |> Radio.disabledOption
        ]
    , Radio.selected model.shipping -- Maybe Shipping
    , Radio.onChange ShippingChanged -- Shipping -> Msg
    ]"""
            }
            (grid playground
                280
                [ stack playground
                    [ Radio.view
                        (Options.klarRadio playground
                            (List.concat
                                [ Config.keep playground "Radio" "label" (Radio.label "Shipping method")
                                , Config.keep playground "Radio" "id" (Radio.id "radio-method")
                                , Config.keep playground
                                    "Radio"
                                    "options"
                                    (Radio.options
                                        [ Radio.option Standard "Standard"
                                            |> Radio.withDescription "Three to five working days."
                                        , Radio.option Express "Express"
                                            |> Radio.withDescription "Delivered the next working day if ordered before 2 pm."
                                        , Radio.option Freight "Freight"
                                        , Radio.option Pickup "Pick up in store" |> Radio.disabledOption
                                        ]
                                    )
                                , Config.keep playground "Radio" "selected" (Radio.selected model.shipping)
                                , Config.keep playground "Radio" "onChange" (Radio.onChange ShippingChanged)
                                ]
                            )
                        )
                    , readout ("Chosen: " ++ (model.shipping |> Maybe.map shippingName |> Maybe.withDefault "nothing"))
                    ]
                , Radio.view
                    (Options.klarRadio playground
                        (List.concat
                            [ Config.keep playground "Radio" "label" (Radio.label "Preferred contact")
                            , Config.keep playground "Radio" "id" (Radio.id "radio-contact")
                            , Config.keep playground "Radio" "hint" (Radio.hint "Horizontal layout, nothing chosen yet.")
                            , Config.keep playground "Radio" "horizontal" Radio.horizontal
                            , Config.keep playground
                                "Radio"
                                "options"
                                (Radio.options
                                    [ Radio.option "email" "Email"
                                    , Radio.option "phone" "Phone"
                                    , Radio.option "post" "Post"
                                    ]
                                )
                            , Config.keep playground "Radio" "selected" (Radio.selected (pickOf "radio-contact" model))
                            , Config.keep playground "Radio" "onChange" (Radio.onChange (PickChanged "radio-contact"))
                            ]
                        )
                    )
                , Radio.view
                    (Options.klarRadio playground
                        (List.concat
                            [ Config.keep playground "Radio" "label" (Radio.label "Partial delivery")
                            , Config.keep playground "Radio" "id" (Radio.id "radio-partial")
                            , Config.keep playground "Radio" "required" Radio.required
                            , Config.keep playground
                                "Radio"
                                "errorMaybe"
                                (Radio.errorMaybe
                                    (if pickOf "radio-partial" model == Nothing then
                                        Just "Choose one option"

                                     else
                                        Nothing
                                    )
                                )
                            , Config.keep playground
                                "Radio"
                                "options"
                                (Radio.options
                                    [ Radio.option "yes" "Allowed"
                                    , Radio.option "no" "Not allowed"
                                    ]
                                )
                            , Config.keep playground "Radio" "selected" (Radio.selected (pickOf "radio-partial" model))
                            , Config.keep playground "Radio" "onChange" (Radio.onChange (PickChanged "radio-partial"))
                            ]
                        )
                    )
                , Radio.view
                    (Options.klarRadio playground
                        (List.concat
                            [ Config.keep playground "Radio" "label" (Radio.label "Disabled group")
                            , Config.keep playground "Radio" "id" (Radio.id "radio-disabled")
                            , Config.keep playground "Radio" "disabled" (Radio.disabled True)
                            , Config.keep playground "Radio" "options" (Radio.options [ Radio.option "a" "Option A", Radio.option "b" "Option B" ])
                            , Config.keep playground "Radio" "selected" (Radio.selected (Just "b"))
                            ]
                        )
                    )
                ]
            )
        , Doc.configuredExample playground
            [ "Radio" ]
            { title = "Groups without an id"
            , description = Just "Two groups have the same label and no id. The name of a group is made from the label and the texts of its options, so they are two groups: choosing in one does not change the other. (Two groups with the same label and the same texts need an id each.)"
            , code = Just """Radio.view
    [ Radio.label "Notification"
    , Radio.options [ Radio.option Sms "SMS", Radio.option Email "Email" ]
    , Radio.selected model.first
    , Radio.onChange FirstChanged
    ]

Radio.view
    [ Radio.label "Notification"
    , Radio.options [ Radio.option Call "Phone call", Radio.option Letter "Letter" ]
    , Radio.selected model.second
    , Radio.onChange SecondChanged
    ]"""
            }
            (grid playground
                280
                [ Radio.view
                    (Options.klarRadio playground
                        (List.concat
                            [ Config.keep playground "Radio" "label" (Radio.label "Notification")
                            , Config.keep playground "Radio" "options" (Radio.options [ Radio.option "sms" "SMS", Radio.option "email" "Email" ])
                            , Config.keep playground "Radio" "selected" (Radio.selected (pickOf "radio-noid-a" model))
                            , Config.keep playground "Radio" "onChange" (Radio.onChange (PickChanged "radio-noid-a"))
                            ]
                        )
                    )
                , Radio.view
                    (Options.klarRadio playground
                        (List.concat
                            [ Config.keep playground "Radio" "label" (Radio.label "Notification")
                            , Config.keep playground "Radio" "options" (Radio.options [ Radio.option "call" "Phone call", Radio.option "letter" "Letter" ])
                            , Config.keep playground "Radio" "selected" (Radio.selected (pickOf "radio-noid-b" model))
                            , Config.keep playground "Radio" "onChange" (Radio.onChange (PickChanged "radio-noid-b"))
                            ]
                        )
                    )
                ]
            )
        , Doc.configuredExample playground
            [ "Radio" ]
            { title = "Radio cards with content"
            , description = Just "withContent draws each option as a card with a small preview under its text. The chosen card is outlined in the primary color and a click anywhere on it chooses it. The keyboard is that of the group: Tab to the chosen card, the arrow keys move and choose. The content is for the eyes only; the accessible name is the option's text."
            , code = Just """Radio.view
    [ Radio.label "Layout template"
    , Radio.id "radio-template"
    , Radio.options
        [ Radio.option Kanban "Kanban board"
            |> Radio.withDescription "Columns for each status."
            |> Radio.withContent [ templatePreview Kanban ]
        , Radio.option Table "Table"
            |> Radio.withContent [ templatePreview Table ]
        , Radio.option Timeline "Timeline"
            |> Radio.withContent [ templatePreview Timeline ]
        ]
    , Radio.selected model.template
    , Radio.onChange TemplateChanged
    ]"""
            }
            (grid playground
                420
                [ Radio.view
                    (Options.klarRadio playground
                        (List.concat
                            [ Config.keep playground "Radio" "label" (Radio.label (tr lang "Layout template" "Oppsettmal"))
                            , Config.keep playground "Radio" "id" (Radio.id "radio-template")
                            , Config.keep playground
                                "Radio"
                                "options"
                                (Radio.options
                                    [ Radio.option "kanban" (tr lang "Kanban board" "Kanban-tavle")
                                        |> Radio.withDescription (tr lang "Columns for each status." "Kolonner for hver status.")
                                        |> Radio.withContent [ templatePreview "kanban" ]
                                    , Radio.option "table" (tr lang "Table" "Tabell")
                                        |> Radio.withContent [ templatePreview "table" ]
                                    , Radio.option "timeline" (tr lang "Timeline" "Tidslinje")
                                        |> Radio.withContent [ templatePreview "timeline" ]
                                    ]
                                )
                            , Config.keep playground "Radio" "selected" (Radio.selected (pickOf "radio-template" model))
                            , Config.keep playground "Radio" "onChange" (Radio.onChange (PickChanged "radio-template"))
                            ]
                        )
                    )
                ]
            )
        , Doc.configuredExample playground
            [ "CheckboxGroup" ]
            { title = "Checkbox group"
            , description = Just "\"Select all\" is tri-state, and its text can be changed with selectAllLabel. The selection is a list of the application's own values, in the same order as the options."
            , code = Just """type Extra = GiftWrap | PaperInvoice | Insurance | SameDay

CheckboxGroup.view
    [ CheckboxGroup.label "Extras"
    , CheckboxGroup.options
        [ CheckboxGroup.option GiftWrap "Gift wrap"
        , CheckboxGroup.option PaperInvoice "Paper invoice"
        ]
    , CheckboxGroup.selected model.extras -- List Extra
    , CheckboxGroup.onChange ExtrasChanged -- List Extra -> Msg
    , CheckboxGroup.selectAll
    ]"""
            }
            (grid playground
                280
                [ stack playground
                    [ CheckboxGroup.view
                        (Options.klarCheckboxGroup playground
                            (List.concat
                                [ Config.keep playground "CheckboxGroup" "label" (CheckboxGroup.label "Extras")
                                , Config.keep playground "CheckboxGroup" "id" (CheckboxGroup.id "checks-extras")
                                , Config.keep playground
                                    "CheckboxGroup"
                                    "options"
                                    (CheckboxGroup.options
                                        [ CheckboxGroup.option GiftWrap (extraName GiftWrap)
                                        , CheckboxGroup.option PaperInvoice (extraName PaperInvoice)
                                        , CheckboxGroup.option Insurance (extraName Insurance)
                                            |> CheckboxGroup.withDescription "Covers loss and damage up to $500."
                                        , CheckboxGroup.option SameDay (extraName SameDay) |> CheckboxGroup.disabledOption
                                        ]
                                    )
                                , Config.keep playground "CheckboxGroup" "selected" (CheckboxGroup.selected model.extras)
                                , Config.keep playground "CheckboxGroup" "onChange" (CheckboxGroup.onChange ExtrasChanged)
                                , Config.keep playground "CheckboxGroup" "selectAll" CheckboxGroup.selectAll
                                , Config.keep playground "CheckboxGroup" "settings" (CheckboxGroup.settings (Settings.withLocale lang Settings.default))
                                ]
                            )
                        )
                    , readout ("Chosen: " ++ String.join ", " (List.map extraName model.extras))
                    ]
                , stack playground
                    [ CheckboxGroup.view
                        (Options.klarCheckboxGroup playground
                            (List.concat
                                [ Config.keep playground "CheckboxGroup" "label" (CheckboxGroup.label "Delivery days")
                                , Config.keep playground "CheckboxGroup" "id" (CheckboxGroup.id "checks-days")
                                , Config.keep playground "CheckboxGroup" "hint" (CheckboxGroup.hint "Horizontal layout, small boxes.")
                                , Config.keep playground "CheckboxGroup" "horizontal" CheckboxGroup.horizontal
                                , Config.keep playground "CheckboxGroup" "size" (CheckboxGroup.size Small)
                                , Config.keep playground
                                    "CheckboxGroup"
                                    "options"
                                    (CheckboxGroup.options
                                        [ CheckboxGroup.option "mon" "Mon"
                                        , CheckboxGroup.option "tue" "Tue"
                                        , CheckboxGroup.option "wed" "Wed"
                                        , CheckboxGroup.option "thu" "Thu"
                                        , CheckboxGroup.option "fri" "Fri"
                                        ]
                                    )
                                , Config.keep playground "CheckboxGroup" "selected" (CheckboxGroup.selected (checksOf "checks-days" model))
                                , Config.keep playground "CheckboxGroup" "onChange" (CheckboxGroup.onChange (ChecksChanged "checks-days"))
                                ]
                            )
                        )
                    , readout ("Chosen: " ++ String.join ", " (checksOf "checks-days" model))
                    ]
                , CheckboxGroup.view
                    (Options.klarCheckboxGroup playground
                        (List.concat
                            [ Config.keep playground "CheckboxGroup" "label" (CheckboxGroup.label "Documents")
                            , Config.keep playground "CheckboxGroup" "id" (CheckboxGroup.id "checks-documents")
                            , Config.keep playground "CheckboxGroup" "required" CheckboxGroup.required
                            , Config.keep playground
                                "CheckboxGroup"
                                "errorMaybe"
                                (CheckboxGroup.errorMaybe
                                    (if List.isEmpty (checksOf "checks-documents" model) then
                                        Just "Choose at least one document"

                                     else
                                        Nothing
                                    )
                                )
                            , Config.keep playground
                                "CheckboxGroup"
                                "options"
                                (CheckboxGroup.options
                                    [ CheckboxGroup.option "invoice" "Invoice"
                                    , CheckboxGroup.option "packing-list" "Packing list"
                                    , CheckboxGroup.option "customs" "Customs declaration"
                                    ]
                                )
                            , Config.keep playground "CheckboxGroup" "selected" (CheckboxGroup.selected (checksOf "checks-documents" model))
                            , Config.keep playground "CheckboxGroup" "onChange" (CheckboxGroup.onChange (ChecksChanged "checks-documents"))
                            , Config.keep playground "CheckboxGroup" "selectAllLabel" (CheckboxGroup.selectAllLabel "All documents")
                            , Config.keep playground "CheckboxGroup" "settings" (CheckboxGroup.settings (Settings.withLocale lang Settings.default))
                            ]
                        )
                    )
                , CheckboxGroup.view
                    (Options.klarCheckboxGroup playground
                        (List.concat
                            [ Config.keep playground "CheckboxGroup" "label" (CheckboxGroup.label "Disabled group")
                            , Config.keep playground "CheckboxGroup" "id" (CheckboxGroup.id "checks-disabled")
                            , Config.keep playground "CheckboxGroup" "disabled" (CheckboxGroup.disabled True)
                            , Config.keep playground "CheckboxGroup" "options" (CheckboxGroup.options [ CheckboxGroup.option "a" "Option A", CheckboxGroup.option "b" "Option B" ])
                            , Config.keep playground "CheckboxGroup" "selected" (CheckboxGroup.selected [ "a" ])
                            ]
                        )
                    )
                ]
            )
        , Doc.configuredExample playground
            [ "Radio", "CheckboxGroup" ]
            { title = "Read only"
            , description = Just "For a record the user may read but not change. Unlike disabled, nothing is dimmed and Tab still reaches the controls (the chosen option of a group), so a screen reader reads the value with \"read only\"; a click, Space or an arrow key changes nothing. Turn it off to edit."
            , code = Just """Radio.view [ Radio.label "Delivery", Radio.readOnly model.locked, ... ]
CheckboxGroup.view [ CheckboxGroup.label "Documents", CheckboxGroup.readOnly model.locked, ... ]
Checkbox.view [ Checkbox.label "Newsletter", Checkbox.readOnly model.locked, ... ]
Switch.view [ Switch.label "Active", Switch.readOnly model.locked, ... ]
SegmentedControl.view [ SegmentedControl.label "Period", SegmentedControl.readOnly model.locked, ... ]
Slider.view [ Slider.label "Discount", Slider.readOnly model.locked, ... ]"""
            }
            (stack playground
                [ Switch.view
                    (Options.klarSwitch playground
                        (List.concat
                            [ Config.keep playground "Switch" "label" (Switch.label "Read only")
                            , Config.keep playground "Switch" "id" (Switch.id "readonly-toggle")
                            , Config.keep playground "Switch" "checked" (Switch.checked model.readOnly)
                            , Config.keep playground "Switch" "onCheck" (Switch.onCheck ReadOnlyChecked)
                            , Config.keep playground "Switch" "settings" (Switch.settings (Settings.withLocale lang Settings.default))
                            ]
                        )
                    )
                , grid playground
                    240
                    [ Radio.view
                        (Options.klarRadio playground
                            (List.concat
                                [ Config.keep playground "Radio" "label" (Radio.label "Delivery")
                                , Config.keep playground "Radio" "id" (Radio.id "radio-readonly")
                                , Config.keep playground "Radio" "readOnly" (Radio.readOnly model.readOnly)
                                , Config.keep playground
                                    "Radio"
                                    "options"
                                    (Radio.options
                                        [ Radio.option "standard" "Standard"
                                        , Radio.option "express" "Express"
                                        , Radio.option "pickup" "Pick up in store"
                                        ]
                                    )
                                , Config.keep playground "Radio" "selected" (Radio.selected (pickOf "radio-readonly" model))
                                , Config.keep playground "Radio" "onChange" (Radio.onChange (PickChanged "radio-readonly"))
                                ]
                            )
                        )
                    , CheckboxGroup.view
                        (Options.klarCheckboxGroup playground
                            (List.concat
                                [ Config.keep playground "CheckboxGroup" "label" (CheckboxGroup.label "Documents")
                                , Config.keep playground "CheckboxGroup" "id" (CheckboxGroup.id "checks-readonly")
                                , Config.keep playground "CheckboxGroup" "readOnly" (CheckboxGroup.readOnly model.readOnly)
                                , Config.keep playground
                                    "CheckboxGroup"
                                    "options"
                                    (CheckboxGroup.options
                                        [ CheckboxGroup.option "invoice" "Invoice"
                                        , CheckboxGroup.option "packing-list" "Packing list"
                                        ]
                                    )
                                , Config.keep playground "CheckboxGroup" "selected" (CheckboxGroup.selected (checksOf "checks-readonly" model))
                                , Config.keep playground "CheckboxGroup" "onChange" (CheckboxGroup.onChange (ChecksChanged "checks-readonly"))
                                , Config.keep playground "CheckboxGroup" "settings" (CheckboxGroup.settings (Settings.withLocale lang Settings.default))
                                ]
                            )
                        )
                    , stack playground
                        [ Checkbox.view
                            (Options.klarCheckbox playground
                                (List.concat
                                    [ Config.keep playground "Checkbox" "label" (Checkbox.label "Newsletter")
                                    , Config.keep playground "Checkbox" "id" (Checkbox.id "check-readonly")
                                    , Config.keep playground "Checkbox" "readOnly" (Checkbox.readOnly model.readOnly)
                                    , Config.keep playground "Checkbox" "checked" (Checkbox.checked (flagOf "check-readonly" model))
                                    , Config.keep playground "Checkbox" "onCheck" (Checkbox.onCheck (FlagChanged "check-readonly"))
                                    ]
                                )
                            )
                        , Switch.view
                            (Options.klarSwitch playground
                                (List.concat
                                    [ Config.keep playground "Switch" "label" (Switch.label "Active customer")
                                    , Config.keep playground "Switch" "id" (Switch.id "sw-readonly")
                                    , Config.keep playground "Switch" "readOnly" (Switch.readOnly model.readOnly)
                                    , Config.keep playground "Switch" "checked" (Switch.checked (flagOf "sw-readonly" model))
                                    , Config.keep playground "Switch" "onCheck" (Switch.onCheck (FlagChanged "sw-readonly"))
                                    , Config.keep playground "Switch" "settings" (Switch.settings (Settings.withLocale lang Settings.default))
                                    ]
                                )
                            )
                        , Slider.view
                            (Options.klarSlider playground
                                (List.concat
                                    [ Config.keep playground "Slider" "label" (Slider.label "Discount")
                                    , Config.keep playground "Slider" "id" (Slider.id "slider-readonly")
                                    , Config.keep playground "Slider" "readOnly" (Slider.readOnly model.readOnly)
                                    , Config.keep playground "Slider" "max" (Slider.max 50)
                                    , Config.keep playground "Slider" "step" (Slider.step 5)
                                    , Config.keep playground "Slider" "value" (Slider.value (levelOf "slider-discount" model))
                                    , Config.keep playground "Slider" "onInput" (Slider.onInput (LevelChanged "slider-discount"))
                                    , Config.keep playground "Slider" "unit" (Slider.unit "%")
                                    ]
                                )
                            )
                        , SegmentedControl.view
                            (Options.klarSegmentedControl playground
                                (List.concat
                                    [ Config.keep playground "SegmentedControl" "label" (SegmentedControl.label "Period")
                                    , Config.keep playground "SegmentedControl" "id" (SegmentedControl.id "seg-readonly")
                                    , Config.keep playground "SegmentedControl" "readOnly" (SegmentedControl.readOnly model.readOnly)
                                    , Config.keep playground "SegmentedControl" "options" (SegmentedControl.options (letters "Day" "Week" "Month"))
                                    , Config.keep playground "SegmentedControl" "selected" (SegmentedControl.selected (segmentOf "seg-readonly" model))
                                    , Config.keep playground "SegmentedControl" "onChange" (SegmentedControl.onChange (PickChanged "seg-readonly"))
                                    ]
                                )
                            )
                        ]
                    ]
                ]
            )
        , Doc.configuredExample playground
            [ "Radio", "CheckboxGroup" ]
            { title = "Long texts in a narrow place"
            , description = Just "Labels and descriptions wrap over several lines without moving the control itself."
            , code = Nothing
            }
            (narrow playground
                340
                [ stack playground
                    [ Radio.view
                        (Options.klarRadio playground
                            (List.concat
                                [ Config.keep playground "Radio" "label" (Radio.label "What should the carrier do when nobody is at the delivery address at the agreed time?")
                                , Config.keep playground "Radio" "id" (Radio.id "radio-long")
                                , Config.keep playground
                                    "Radio"
                                    "options"
                                    (Radio.options
                                        [ Radio.option "a" "Leave the parcel with a neighbour or at the nearest pick-up point and send a notification by email"
                                            |> Radio.withDescription "The carrier keeps the parcel for up to seven days before it goes back to the warehouse."
                                        , Radio.option "b" "Try again the next working day"
                                        ]
                                    )
                                , Config.keep playground "Radio" "selected" (Radio.selected (pickOf "radio-long" model))
                                , Config.keep playground "Radio" "onChange" (Radio.onChange (PickChanged "radio-long"))
                                ]
                            )
                        )
                    , CheckboxGroup.view
                        (Options.klarCheckboxGroup playground
                            (List.concat
                                [ Config.keep playground "CheckboxGroup" "label" (CheckboxGroup.label "Send a copy of the delivery confirmation to these recipients")
                                , Config.keep playground "CheckboxGroup" "id" (CheckboxGroup.id "checks-long")
                                , Config.keep playground
                                    "CheckboxGroup"
                                    "options"
                                    (CheckboxGroup.options
                                        [ CheckboxGroup.option "manager" "The account manager and the responsible warehouse supervisor"
                                        , CheckboxGroup.option "accounts" "Accounts payable"
                                            |> CheckboxGroup.withDescription "Only the addresses registered as invoice recipients on the customer record."
                                        ]
                                    )
                                , Config.keep playground "CheckboxGroup" "selected" (CheckboxGroup.selected (checksOf "checks-long" model))
                                , Config.keep playground "CheckboxGroup" "onChange" (CheckboxGroup.onChange (ChecksChanged "checks-long"))
                                ]
                            )
                        )
                    , Switch.view
                        (Options.klarSwitch playground
                            (List.concat
                                [ Config.keep playground "Switch" "label" (Switch.label "Send the invoice to the accounting system of the customer when the order is delivered")
                                , Config.keep playground "Switch" "id" (Switch.id "sw-long")
                                , Config.keep playground "Switch" "hint" (Switch.hint "The invoice is sent through the e-invoicing network and cannot be recalled once it has been delivered.")
                                , Config.keep playground "Switch" "checked" (Switch.checked (flagOf "sw-long" model))
                                , Config.keep playground "Switch" "onCheck" (Switch.onCheck (FlagChanged "sw-long"))
                                ]
                            )
                        )
                    ]
                ]
            )
        ]



-- SWITCH


switches : Config.Config -> Locale -> Model -> Html Msg
switches playground lang model =
    Doc.configuredSection playground
        [ "Switch" ]
        "Switch"
        "A switch (role=switch) for settings that take effect at once. Space toggles it. While the application is saving, the knob shows a spinner, clicks and Space change nothing, and the switch keeps the keyboard focus."
        [ Doc.configuredExample playground
            [ "Switch" ]
            { title = "Switch with a hint"
            , description = Just "Sizes, disabled, error, and a save that takes time (click the last one, then press Space again while it saves: the focus stays)."
            , code = Just """Switch.view
    [ Switch.label "Email updates"
    , Switch.hint "You get an email when an order changes status."
    , Switch.checked model.notify
    , Switch.onCheck NotifyChecked
    , Switch.loading model.saving
    ]

-- update: a press while saving sends the value the switch already has
NotifyChecked value ->
    if value == model.notify then
        ( model, Cmd.none )

    else
        ( { model | notify = value, saving = True }, saveNotify value )"""
            }
            (grid playground
                300
                [ stack playground
                    [ Switch.view
                        (Options.klarSwitch playground
                            (List.concat
                                [ Config.keep playground "Switch" "label" (Switch.label "Email updates")
                                , Config.keep playground "Switch" "id" (Switch.id "sw-email")
                                , Config.keep playground "Switch" "hint" (Switch.hint "You get an email when an order changes status.")
                                , Config.keep playground "Switch" "checked" (Switch.checked (flagOf "sw-email" model))
                                , Config.keep playground "Switch" "onCheck" (Switch.onCheck (FlagChanged "sw-email"))
                                , Config.keep playground "Switch" "settings" (Switch.settings (Settings.withLocale lang Settings.default))
                                ]
                            )
                        )
                    , Switch.view
                        (Options.klarSwitch playground
                            (List.concat
                                [ Config.keep playground "Switch" "label" (Switch.label "SMS updates")
                                , Config.keep playground "Switch" "id" (Switch.id "sw-sms")
                                , Config.keep playground "Switch" "checked" (Switch.checked (flagOf "sw-sms" model))
                                , Config.keep playground "Switch" "onCheck" (Switch.onCheck (FlagChanged "sw-sms"))
                                , Config.keep playground "Switch" "size" (Switch.size Small)
                                , Config.keep playground "Switch" "settings" (Switch.settings (Settings.withLocale lang Settings.default))
                                ]
                            )
                        )
                    , Switch.view
                        (Options.klarSwitch playground
                            (List.concat
                                [ Config.keep playground "Switch" "label" (Switch.label "Large switch")
                                , Config.keep playground "Switch" "id" (Switch.id "sw-large")
                                , Config.keep playground "Switch" "checked" (Switch.checked (flagOf "sw-large" model))
                                , Config.keep playground "Switch" "onCheck" (Switch.onCheck (FlagChanged "sw-large"))
                                , Config.keep playground "Switch" "size" (Switch.size Large)
                                , Config.keep playground "Switch" "settings" (Switch.settings (Settings.withLocale lang Settings.default))
                                ]
                            )
                        )
                    ]
                , stack playground
                    [ Switch.view
                        (Options.klarSwitch playground
                            (List.concat
                                [ Config.keep playground "Switch" "label" (Switch.label "Disabled (off)")
                                , Config.keep playground "Switch" "id" (Switch.id "sw-disabled-off")
                                , Config.keep playground "Switch" "disabled" (Switch.disabled True)
                                ]
                            )
                        )
                    , Switch.view
                        (Options.klarSwitch playground
                            (List.concat
                                [ Config.keep playground "Switch" "label" (Switch.label "Disabled (on)")
                                , Config.keep playground "Switch" "id" (Switch.id "sw-disabled-on")
                                , Config.keep playground "Switch" "disabled" (Switch.disabled True)
                                , Config.keep playground "Switch" "checked" (Switch.checked True)
                                ]
                            )
                        )
                    , Switch.view
                        (Options.klarSwitch playground
                            (List.concat
                                [ Config.keep playground "Switch" "label" (Switch.label "Show prices with tax")
                                , Config.keep playground "Switch" "id" (Switch.id "sw-error")
                                , Config.keep playground "Switch" "checked" (Switch.checked (flagOf "sw-error" model))
                                , Config.keep playground "Switch" "onCheck" (Switch.onCheck (FlagChanged "sw-error"))
                                , Config.keep playground
                                    "Switch"
                                    "errorMaybe"
                                    (Switch.errorMaybe
                                        (if flagOf "sw-error" model then
                                            Nothing

                                         else
                                            Just "Prices for consumers must include tax"
                                        )
                                    )
                                , Config.keep playground "Switch" "settings" (Switch.settings (Settings.withLocale lang Settings.default))
                                ]
                            )
                        )
                    , Switch.view
                        (Options.klarSwitch playground
                            (List.concat
                                [ Config.keep playground "Switch" "label" (Switch.label "Saving to the server")
                                , Config.keep playground "Switch" "id" (Switch.id "sw-saving")
                                , Config.keep playground "Switch" "hint" (Switch.hint "The switch shows a spinner for a second and ignores clicks meanwhile.")
                                , Config.keep playground "Switch" "checked" (Switch.checked (flagOf "sw-saving" model))
                                , Config.keep playground "Switch" "loading" (Switch.loading model.saving)
                                , Config.keep playground "Switch" "onCheck" (Switch.onCheck SavingChecked)
                                , Config.keep playground "Switch" "settings" (Switch.settings (Settings.withLocale lang Settings.default))
                                ]
                            )
                        )
                    ]
                ]
            )
        , Doc.configuredExample playground
            [ "Switch" ]
            { title = "List of settings"
            , description = Just "With controlAtEnd the switch sits at the far end of the line, as in a list of settings."
            , code = Just """Switch.view [ Switch.label "Daily report", Switch.controlAtEnd, Switch.checked model.dailyReport, Switch.onCheck DailyReportChecked ]"""
            }
            (Card.view (Options.klarCard playground (List.concat [ Config.keep playground "Card" "title" (Card.title "Notifications") ]))
                [ Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 4) ]))
                    [ Switch.view
                        (Options.klarSwitch playground
                            (List.concat
                                [ Config.keep playground "Switch" "label" (Switch.label "Daily report by email")
                                , Config.keep playground "Switch" "id" (Switch.id "sw-setting-a")
                                , Config.keep playground "Switch" "hint" (Switch.hint "Sent at 07:00 every day.")
                                , Config.keep playground "Switch" "controlAtEnd" Switch.controlAtEnd
                                , Config.keep playground "Switch" "checked" (Switch.checked (flagOf "sw-setting-a" model))
                                , Config.keep playground "Switch" "onCheck" (Switch.onCheck (FlagChanged "sw-setting-a"))
                                ]
                            )
                        )
                    , Layout.divider
                    , Switch.view
                        (Options.klarSwitch playground
                            (List.concat
                                [ Config.keep playground "Switch" "label" (Switch.label "Tell me about new orders")
                                , Config.keep playground "Switch" "id" (Switch.id "sw-setting-b")
                                , Config.keep playground "Switch" "controlAtEnd" Switch.controlAtEnd
                                , Config.keep playground "Switch" "checked" (Switch.checked (flagOf "sw-setting-b" model))
                                , Config.keep playground "Switch" "onCheck" (Switch.onCheck (FlagChanged "sw-setting-b"))
                                ]
                            )
                        )
                    , Layout.divider
                    , Switch.view
                        (Options.klarSwitch playground
                            (List.concat
                                [ Config.keep playground "Switch" "label" (Switch.label "Show the unread counter in the menu")
                                , Config.keep playground "Switch" "id" (Switch.id "sw-setting-c")
                                , Config.keep playground "Switch" "controlAtEnd" Switch.controlAtEnd
                                , Config.keep playground "Switch" "checked" (Switch.checked (flagOf "sw-setting-c" model))
                                , Config.keep playground "Switch" "onCheck" (Switch.onCheck (FlagChanged "sw-setting-c"))
                                ]
                            )
                        )
                    ]
                ]
            )
        ]



-- SEGMENTED CONTROL


segments : Config.Config -> Locale -> Model -> Html Msg
segments playground lang model =
    Doc.configuredSection playground
        [ "SegmentedControl" ]
        "Segmented control"
        "A choice between a few options that look like joined buttons, for views, periods and modes. They are radio buttons underneath: Tab goes to the chosen option, the arrow keys move and choose. One option is always chosen, so selected takes a value, not a Maybe."
        [ Doc.configuredExample playground
            [ "SegmentedControl" ]
            { title = "With icons, periods and full width"
            , description = Just "On the left icons with text (the values are a type of the application), in the middle a period picker, and on the right full width. Each takes the application's settings like every other component; the height follows the density of the page (AppShell.settings or Settings.scope)."
            , code = Just """type Layout = ListLayout | GridLayout | ColumnsLayout

SegmentedControl.view
    [ SegmentedControl.label "View"
    , SegmentedControl.options
        [ SegmentedControl.option ListLayout "List" |> SegmentedControl.withIcon Icon.list
        , SegmentedControl.option GridLayout "Grid" |> SegmentedControl.withIcon Icon.grid
        ]
    , SegmentedControl.selected model.layout -- Layout
    , SegmentedControl.onChange LayoutChanged -- Layout -> Msg
    , SegmentedControl.settings model.settings
    ]"""
            }
            (grid playground
                300
                [ SegmentedControl.view
                    (Options.klarSegmentedControl playground
                        (List.concat
                            [ Config.keep playground "SegmentedControl" "label" (SegmentedControl.label "View")
                            , Config.keep playground "SegmentedControl" "id" (SegmentedControl.id "seg-view")
                            , Config.keep playground
                                "SegmentedControl"
                                "options"
                                (SegmentedControl.options
                                    [ SegmentedControl.option ListLayout "List" |> SegmentedControl.withIcon Icon.list
                                    , SegmentedControl.option GridLayout "Grid" |> SegmentedControl.withIcon Icon.grid
                                    , SegmentedControl.option ColumnsLayout "Columns" |> SegmentedControl.withIcon Icon.columns
                                    ]
                                )
                            , Config.keep playground "SegmentedControl" "selected" (SegmentedControl.selected model.layout)
                            , Config.keep playground "SegmentedControl" "onChange" (SegmentedControl.onChange LayoutChanged)
                            , Config.keep playground "SegmentedControl" "settings" (SegmentedControl.settings (Settings.withLocale lang Settings.default))
                            ]
                        )
                    )
                , SegmentedControl.view
                    (Options.klarSegmentedControl playground
                        (List.concat
                            [ Config.keep playground "SegmentedControl" "label" (SegmentedControl.label "Period")
                            , Config.keep playground "SegmentedControl" "id" (SegmentedControl.id "seg-period")
                            , Config.keep playground
                                "SegmentedControl"
                                "options"
                                (SegmentedControl.options
                                    [ SegmentedControl.option "day" "Day"
                                    , SegmentedControl.option "week" "Week"
                                    , SegmentedControl.option "month" "Month"
                                    , SegmentedControl.option "year" "Year" |> SegmentedControl.withDescription (Locale.pick lang { en = "Not available for this report", nb = "Ikke tilgjengelig for denne rapporten" }) |> SegmentedControl.disabledOption
                                    ]
                                )
                            , Config.keep playground "SegmentedControl" "selected" (SegmentedControl.selected (segmentOf "seg-period" model))
                            , Config.keep playground "SegmentedControl" "onChange" (SegmentedControl.onChange (PickChanged "seg-period"))
                            , Config.keep playground "SegmentedControl" "settings" (SegmentedControl.settings (Settings.withLocale lang Settings.default))
                            ]
                        )
                    )
                , SegmentedControl.view
                    (Options.klarSegmentedControl playground
                        (List.concat
                            [ Config.keep playground "SegmentedControl" "label" (SegmentedControl.label "Owner (full width)")
                            , Config.keep playground "SegmentedControl" "id" (SegmentedControl.id "seg-owner")
                            , Config.keep playground "SegmentedControl" "fullWidth" SegmentedControl.fullWidth
                            , Config.keep playground
                                "SegmentedControl"
                                "options"
                                (SegmentedControl.options
                                    [ SegmentedControl.option "all" "All"
                                    , SegmentedControl.option "mine" "Mine"
                                    , SegmentedControl.option "unassigned" "Unassigned"
                                    ]
                                )
                            , Config.keep playground "SegmentedControl" "selected" (SegmentedControl.selected (segmentOf "seg-owner" model))
                            , Config.keep playground "SegmentedControl" "onChange" (SegmentedControl.onChange (PickChanged "seg-owner"))
                            , Config.keep playground "SegmentedControl" "settings" (SegmentedControl.settings (Settings.withLocale lang Settings.default))
                            ]
                        )
                    )
                ]
            )
        , Doc.configuredExample playground
            [ "SegmentedControl" ]
            { title = "Sizes, icon only, error and disabled"
            , description = Just "A segment made with iconOption has only an icon; its text is the accessible name and the tooltip, so it cannot be forgotten. A label that the segments make clear is kept for screen readers with labelHidden."
            , code = Just """SegmentedControl.view
    [ SegmentedControl.label "Layout"
    , SegmentedControl.labelHidden
    , SegmentedControl.options
        [ SegmentedControl.iconOption ListLayout Icon.list "List"
        , SegmentedControl.iconOption GridLayout Icon.grid "Grid"
        ]
    , SegmentedControl.selected model.layout
    , SegmentedControl.onChange LayoutChanged
    ]"""
            }
            (grid playground
                260
                [ SegmentedControl.view
                    (Options.klarSegmentedControl playground
                        (List.concat
                            [ Config.keep playground "SegmentedControl" "label" (SegmentedControl.label "Small")
                            , Config.keep playground "SegmentedControl" "labelHidden" SegmentedControl.labelHidden
                            , Config.keep playground "SegmentedControl" "id" (SegmentedControl.id "seg-small")
                            , Config.keep playground "SegmentedControl" "size" (SegmentedControl.size Small)
                            , Config.keep playground "SegmentedControl" "options" (SegmentedControl.options (letters "A" "B" "C"))
                            , Config.keep playground "SegmentedControl" "selected" (SegmentedControl.selected (segmentOf "seg-small" model))
                            , Config.keep playground "SegmentedControl" "onChange" (SegmentedControl.onChange (PickChanged "seg-small"))
                            ]
                        )
                    )
                , SegmentedControl.view
                    (Options.klarSegmentedControl playground
                        (List.concat
                            [ Config.keep playground "SegmentedControl" "label" (SegmentedControl.label "Large")
                            , Config.keep playground "SegmentedControl" "labelHidden" SegmentedControl.labelHidden
                            , Config.keep playground "SegmentedControl" "id" (SegmentedControl.id "seg-large")
                            , Config.keep playground "SegmentedControl" "size" (SegmentedControl.size Large)
                            , Config.keep playground "SegmentedControl" "options" (SegmentedControl.options (letters "A" "B" "C"))
                            , Config.keep playground "SegmentedControl" "selected" (SegmentedControl.selected (segmentOf "seg-large" model))
                            , Config.keep playground "SegmentedControl" "onChange" (SegmentedControl.onChange (PickChanged "seg-large"))
                            ]
                        )
                    )
                , SegmentedControl.view
                    (Options.klarSegmentedControl playground
                        (List.concat
                            [ Config.keep playground "SegmentedControl" "label" (SegmentedControl.label "Icons only")
                            , Config.keep playground "SegmentedControl" "labelHidden" SegmentedControl.labelHidden
                            , Config.keep playground "SegmentedControl" "id" (SegmentedControl.id "seg-icons")
                            , Config.keep playground
                                "SegmentedControl"
                                "options"
                                (SegmentedControl.options
                                    [ SegmentedControl.iconOption "list" Icon.list "List"
                                    , SegmentedControl.iconOption "grid" Icon.grid "Grid"
                                    ]
                                )
                            , Config.keep playground "SegmentedControl" "selected" (SegmentedControl.selected (segmentOf "seg-icons" model))
                            , Config.keep playground "SegmentedControl" "onChange" (SegmentedControl.onChange (PickChanged "seg-icons"))
                            ]
                        )
                    )
                , SegmentedControl.view
                    (Options.klarSegmentedControl playground
                        (List.concat
                            [ Config.keep playground "SegmentedControl" "label" (SegmentedControl.label "Choice with an error")
                            , Config.keep playground "SegmentedControl" "id" (SegmentedControl.id "seg-error")
                            , Config.keep playground "SegmentedControl" "required" SegmentedControl.required
                            , Config.keep playground
                                "SegmentedControl"
                                "errorMaybe"
                                (SegmentedControl.errorMaybe
                                    (if segmentOf "seg-error" model == "third" then
                                        Just "Third is not allowed for this report"

                                     else
                                        Nothing
                                    )
                                )
                            , Config.keep playground "SegmentedControl" "options" (SegmentedControl.options (letters "First" "Second" "Third"))
                            , Config.keep playground "SegmentedControl" "selected" (SegmentedControl.selected (segmentOf "seg-error" model))
                            , Config.keep playground "SegmentedControl" "onChange" (SegmentedControl.onChange (PickChanged "seg-error"))
                            ]
                        )
                    )
                , SegmentedControl.view
                    (Options.klarSegmentedControl playground
                        (List.concat
                            [ Config.keep playground "SegmentedControl" "label" (SegmentedControl.label "Disabled")
                            , Config.keep playground "SegmentedControl" "id" (SegmentedControl.id "seg-disabled")
                            , Config.keep playground "SegmentedControl" "disabled" (SegmentedControl.disabled True)
                            , Config.keep playground "SegmentedControl" "options" (SegmentedControl.options (letters "Off" "On" "Auto"))
                            , Config.keep playground "SegmentedControl" "selected" (SegmentedControl.selected "on")
                            ]
                        )
                    )
                ]
            )
        , Doc.configuredExample playground
            [ "SegmentedControl" ]
            { title = "Long texts in a narrow place"
            , description = Just "The text is cut with an ellipsis when the options do not fit."
            , code = Nothing
            }
            (narrow playground
                340
                [ SegmentedControl.view
                    (Options.klarSegmentedControl playground
                        (List.concat
                            [ Config.keep playground "SegmentedControl" "label" (SegmentedControl.label "Who can see this report?")
                            , Config.keep playground "SegmentedControl" "id" (SegmentedControl.id "seg-long")
                            , Config.keep playground "SegmentedControl" "fullWidth" SegmentedControl.fullWidth
                            , Config.keep playground
                                "SegmentedControl"
                                "options"
                                (SegmentedControl.options
                                    [ SegmentedControl.option "all" "Everyone in the whole company, across all warehouses and offices"
                                    , SegmentedControl.option "unit" "Only my warehouse"
                                    ]
                                )
                            , Config.keep playground "SegmentedControl" "selected" (SegmentedControl.selected (segmentOf "seg-long" model))
                            , Config.keep playground "SegmentedControl" "onChange" (SegmentedControl.onChange (PickChanged "seg-long"))
                            ]
                        )
                    )
                ]
            )
        ]


{-| Three options whose value is their text.
-}
letters : String -> String -> String -> List (SegmentedControl.Option String)
letters first second third =
    [ SegmentedControl.option (String.toLower first) first
    , SegmentedControl.option (String.toLower second) second
    , SegmentedControl.option (String.toLower third) third
    ]



-- SLIDER


sliders : Config.Config -> Locale -> Model -> Html Msg
sliders playground lang model =
    let
        ( quantityLow, quantityHigh ) =
            rangeOf "range-quantity" model
    in
    Doc.configuredSection playground
        [ "Slider" ]
        "Slider"
        "A slider for one number and for a range. The arrow keys change the value by one step, Page Up and Page Down by ten percent, Home and End jump to the ends. The colored part of the track follows the thumb without JavaScript. On the range slider the thumbs cannot pass each other."
        [ Doc.configuredExample playground
            [ "Slider" ]
            { title = "Single slider"
            , description = Just "With a bubble over the thumb (on hover, focus and drag), tick marks and a unit. Below: marks with text and a value written in your own way."
            , code = Just """Slider.view
    [ Slider.label "Discount"
    , Slider.min 0
    , Slider.max 50
    , Slider.step 5
    , Slider.value model.discount
    , Slider.onInput DiscountChanged
    , Slider.unit "%"
    , Slider.bubble
    , Slider.ticks 10
    ]"""
            }
            (grid playground
                340
                [ Slider.view
                    (Options.klarSlider playground
                        (List.concat
                            [ Config.keep playground "Slider" "label" (Slider.label "Discount")
                            , Config.keep playground "Slider" "id" (Slider.id "slider-discount")
                            , Config.keep playground "Slider" "hint" (Slider.hint "Steps of 5 points.")
                            , Config.keep playground "Slider" "min" (Slider.min 0)
                            , Config.keep playground "Slider" "max" (Slider.max 50)
                            , Config.keep playground "Slider" "step" (Slider.step 5)
                            , Config.keep playground "Slider" "value" (Slider.value (levelOf "slider-discount" model))
                            , Config.keep playground "Slider" "onInput" (Slider.onInput (LevelChanged "slider-discount"))
                            , Config.keep playground "Slider" "unit" (Slider.unit "%")
                            , Config.keep playground "Slider" "bubble" Slider.bubble
                            , Config.keep playground "Slider" "ticks" (Slider.ticks 10)
                            , Config.keep playground "Slider" "settings" (Slider.settings (Settings.withLocale lang Settings.default))
                            ]
                        )
                    )
                , Slider.view
                    (Options.klarSlider playground
                        (List.concat
                            [ Config.keep playground "Slider" "label" (Slider.label "Urgency")
                            , Config.keep playground "Slider" "id" (Slider.id "slider-urgency")
                            , Config.keep playground "Slider" "min" (Slider.min 0)
                            , Config.keep playground "Slider" "max" (Slider.max 100)
                            , Config.keep playground "Slider" "step" (Slider.step 10)
                            , Config.keep playground "Slider" "value" (Slider.value (levelOf "slider-urgency" model))
                            , Config.keep playground "Slider" "onInput" (Slider.onInput (LevelChanged "slider-urgency"))
                            , Config.keep playground "Slider" "marks" (Slider.marks [ ( 0, "Low" ), ( 50, "Normal" ), ( 100, "Urgent" ) ])
                            , Config.keep playground "Slider" "valueFormat" (Slider.valueFormat (\v -> String.fromInt (round (v / 10)) ++ " of 10"))
                            , Config.keep playground "Slider" "settings" (Slider.settings (Settings.withLocale lang Settings.default))
                            ]
                        )
                    )
                ]
            )
        , Doc.configuredExample playground
            [ "Slider" ]
            { title = "Fetch when the thumb is let go"
            , description = Just "onInput keeps the written value up to date while dragging; onCommit is sent once when the thumb is let go (and for every key press), the moment to ask the server for the filtered list."
            , code = Just """Slider.view
    [ Slider.label "Highest price"
    , Slider.max 1000
    , Slider.step 10
    , Slider.value model.maxPrice
    , Slider.onInput PriceMoved -- every step of the drag
    , Slider.onCommit PriceChosen -- once, when the thumb is let go
    ]"""
            }
            (narrow playground
                340
                [ stack playground
                    [ Slider.view
                        (Options.klarSlider playground
                            (List.concat
                                [ Config.keep playground "Slider" "label" (Slider.label "Highest price")
                                , Config.keep playground "Slider" "id" (Slider.id "slider-price")
                                , Config.keep playground "Slider" "max" (Slider.max 1000)
                                , Config.keep playground "Slider" "step" (Slider.step 10)
                                , Config.keep playground "Slider" "value" (Slider.value (levelOf "slider-price" model))
                                , Config.keep playground "Slider" "onInput" (Slider.onInput (LevelChanged "slider-price"))
                                , Config.keep playground "Slider" "onCommit" (Slider.onCommit PriceChosen)
                                , Config.keep playground "Slider" "unit" (Slider.unit "USD")
                                , Config.keep playground "Slider" "settings" (Slider.settings (Settings.withLocale lang Settings.default))
                                ]
                            )
                        )
                    , readout
                        (case model.committed of
                            Just price ->
                                "Fetched the products up to " ++ Format.decimal lang 0 price ++ " USD"

                            Nothing ->
                                "Nothing fetched yet: drag the thumb and let go"
                        )
                    ]
                ]
            )
        , Doc.configuredExample playground
            [ "Slider" ]
            { title = "Range"
            , description = Just "Two thumbs that cannot pass each other, named \"Order quantity, from\" and \"Order quantity, to\" for screen readers. Keep at least 10 pieces between them."
            , code = Just """Slider.viewRange
    [ Slider.label "Order quantity"
    , Slider.min 0
    , Slider.max 500
    , Slider.minGap 10
    , Slider.range model.from model.to
    , Slider.onRangeInput QuantityChanged
    , Slider.unit "pcs"
    ]"""
            }
            (grid playground
                340
                [ Slider.viewRange
                    (Options.klarSlider playground
                        (List.concat
                            [ Config.keep playground "Slider" "label" (Slider.label "Order quantity")
                            , Config.keep playground "Slider" "id" (Slider.id "range-quantity")
                            , Config.keep playground "Slider" "min" (Slider.min 0)
                            , Config.keep playground "Slider" "max" (Slider.max 500)
                            , Config.keep playground "Slider" "minGap" (Slider.minGap 10)
                            , Config.keep playground "Slider" "range" (Slider.range quantityLow quantityHigh)
                            , Config.keep playground "Slider" "onRangeInput" (Slider.onRangeInput (RangeChanged "range-quantity"))
                            , Config.keep playground "Slider" "unit" (Slider.unit "pcs")
                            , Config.keep playground "Slider" "bubble" Slider.bubble
                            , Config.keep playground "Slider" "ticks" (Slider.ticks 50)
                            , Config.keep playground "Slider" "settings" (Slider.settings (Settings.withLocale lang Settings.default))
                            ]
                        )
                    )
                , Slider.viewRange
                    (Options.klarSlider playground
                        (List.concat
                            [ Config.keep playground "Slider" "label" (Slider.label "Disabled range")
                            , Config.keep playground "Slider" "id" (Slider.id "range-disabled")
                            , Config.keep playground "Slider" "disabled" (Slider.disabled True)
                            , Config.keep playground "Slider" "range" (Slider.range 30 70)
                            , Config.keep playground "Slider" "settings" (Slider.settings (Settings.withLocale lang Settings.default))
                            ]
                        )
                    )
                ]
            )
        , Doc.configuredExample playground
            [ "Slider" ]
            { title = "States"
            , description = Just "Disabled and with an error."
            , code = Just """Slider.view [ Slider.label "Threshold", Slider.disabled True, Slider.value 40 ]"""
            }
            (grid playground
                340
                [ Slider.view
                    (Options.klarSlider playground
                        (List.concat
                            [ Config.keep playground "Slider" "label" (Slider.label "Reorder threshold (disabled)")
                            , Config.keep playground "Slider" "id" (Slider.id "slider-disabled")
                            , Config.keep playground "Slider" "disabled" (Slider.disabled True)
                            , Config.keep playground "Slider" "value" (Slider.value 40)
                            , Config.keep playground "Slider" "unit" (Slider.unit "%")
                            , Config.keep playground "Slider" "settings" (Slider.settings (Settings.withLocale lang Settings.default))
                            ]
                        )
                    )
                , Slider.view
                    (Options.klarSlider playground
                        (List.concat
                            [ Config.keep playground "Slider" "label" (Slider.label "Service level")
                            , Config.keep playground "Slider" "id" (Slider.id "slider-service")
                            , Config.keep playground "Slider" "required" Slider.required
                            , Config.keep playground
                                "Slider"
                                "errorMaybe"
                                (Slider.errorMaybe
                                    (if levelOf "slider-service" model < 50 then
                                        Just "The value must be at least 50"

                                     else
                                        Nothing
                                    )
                                )
                            , Config.keep playground "Slider" "value" (Slider.value (levelOf "slider-service" model))
                            , Config.keep playground "Slider" "onInput" (Slider.onInput (LevelChanged "slider-service"))
                            , Config.keep playground "Slider" "unit" (Slider.unit "%")
                            , Config.keep playground "Slider" "settings" (Slider.settings (Settings.withLocale lang Settings.default))
                            ]
                        )
                    )
                ]
            )
        ]


tr : Locale -> String -> String -> String
tr lang en nb =
    if lang == Locale.nb then
        nb

    else
        en


{-| A small wireframe of a layout template for the radio cards. Inline
elements only, since it sits inside the option's label.
-}
templatePreview : String -> Html Never
templatePreview kind =
    let
        block width height =
            Html.span
                [ Attr.style "display" "inline-block"
                , Attr.style "width" width
                , Attr.style "height" height
                , Attr.style "margin" "2px"
                , Attr.style "border-radius" "2px"
                , Attr.style "background" "currentColor"
                , Attr.style "opacity" "0.25"
                , Attr.style "vertical-align" "top"
                ]
                []
    in
    Html.span [ Attr.attribute "aria-hidden" "true" ]
        (case kind of
            "kanban" ->
                [ block "28%" "44px", block "28%" "32px", block "28%" "52px" ]

            "table" ->
                [ block "92%" "8px", block "92%" "8px", block "92%" "8px", block "92%" "8px" ]

            _ ->
                [ block "40%" "8px", block "60%" "8px", block "20%" "8px", block "78%" "8px" ]
        )
