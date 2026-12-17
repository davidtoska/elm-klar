module Page.Gallery.Rules exposing (Model, Msg, init, subscriptions, update, view)

{-| Gallery page: the rule builder, the filter bar and saved views.

The main example is a workbench where the three components edit one rule and a
table of the 3,000 sample orders is filtered with `Rule.matches`.

-}

import Html exposing (Html)
import Html.Lazy
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.Date as Date
import Klar.FilterBar as FilterBar
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.Rule as Rule exposing (Combinator(..), Operator(..), Rule(..))
import Klar.RuleBuilder as RuleBuilder
import Klar.SavedViews as SavedViews
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Gallery.DataDisplay.Pretend as Pretend
import Page.Gallery.Tables.States as States
import Process
import Showcase.Config as Config
import Showcase.Doc as Doc
import Showcase.Fixture.Types as Types exposing (OrderId, OrderStatus(..), Priority(..), allOrderStatuses, allPriorities, orderStatusLabel, priorityLabel)
import Showcase.Options as Options
import Showcase.Sample as Sample
import Task
import View.Ids exposing (orderRows)
import View.Labels as Labels



-- MODEL


type alias Model =
    { workbench : Bench
    , table : Table.State OrderId
    , applied : Rule
    , matchCount : Int
    , slow : Bool
    , counting : Bool
    , version : Int
    , empty : RuleBuilder.State
    , invalid : RuleBuilder.State
    , narrow : RuleBuilder.State
    , narrowCount : Int
    , plain : RuleBuilder.State
    , plainCount : Int
    , quick : FilterBar.State
    , quickCount : Int
    , noViews : SavedViews.State
    , dialog : Modal.State
    , draft : RuleBuilder.State
    , dialogRule : Rule
    , dialogCount : Int
    , norwegian : Bench
    , norwegianCount : Int
    , demo : States.Demo
    , stateBuilder : RuleBuilder.State
    , stateFilters : FilterBar.State
    , stateViews : SavedViews.State
    , stateTable : Table.State OrderId
    }


{-| The three components that edit one rule, and the rule they share.
-}
type alias Bench =
    { builder : RuleBuilder.State
    , filters : FilterBar.State
    , views : SavedViews.State
    , rule : Rule
    }


type Msg
    = WorkbenchMsg BenchMsg
    | TableMsg Table.Msg
    | ResetAll
    | SlowToggled Bool
    | Counted Int
    | EmptyMsg RuleBuilder.Msg
    | InvalidMsg RuleBuilder.Msg
    | CheckInvalid
    | HideInvalid
    | NarrowMsg RuleBuilder.Msg
    | PlainMsg RuleBuilder.Msg
    | QuickMsg FilterBar.Msg
    | NoViewsMsg SavedViews.Msg
    | DialogOpened
    | DialogMsg Modal.Msg
    | DraftMsg RuleBuilder.Msg
    | DialogApplied
    | DialogCancelled
    | NorwegianMsg BenchMsg
    | StatePicked String
    | StateRetry
    | StateRetryDone
    | StateBuilderMsg RuleBuilder.Msg
    | StateFiltersMsg FilterBar.Msg
    | StateViewsMsg SavedViews.Msg
    | StateTableMsg Table.Msg


type BenchMsg
    = BuilderMsg RuleBuilder.Msg
    | FiltersMsg FilterBar.Msg
    | ViewsMsg SavedViews.Msg
    | NewViewAsked


init : ( Model, Cmd Msg )
init =
    ( { workbench = newBench "rules-bench" preloaded seededViews (Just "Confirmed and urgent or large")
      , table = Table.init "rules-bench-table"
      , applied = preloaded
      , matchCount = countMatches preloaded
      , slow = False
      , counting = False
      , version = 0
      , empty = RuleBuilder.init "rules-empty"
      , invalid = RuleBuilder.init "rules-invalid" |> RuleBuilder.setRule invalidRule |> RuleBuilder.showIssues
      , narrow = RuleBuilder.init "rules-narrow" |> RuleBuilder.setRule narrowRule
      , narrowCount = countMatches narrowRule
      , plain = RuleBuilder.init "rules-plain" |> RuleBuilder.setRule narrowRule
      , plainCount = countMatches narrowRule
      , quick = FilterBar.init "rules-quick"
      , quickCount = List.length Sample.orders
      , noViews = SavedViews.init "rules-no-views"
      , dialog = Modal.init "rules-dialog"
      , draft = RuleBuilder.init "rules-dialog-builder"
      , dialogRule = dialogStart
      , dialogCount = countMatches dialogStart
      , norwegian = newBench "rules-nb" norwegianRule norwegianViews (Just "Bekreftet i Oslo")
      , norwegianCount = countWith norwegianFields norwegianRule
      , demo = States.init
      , stateBuilder = RuleBuilder.init "rules-states" |> RuleBuilder.setRule confirmed
      , stateFilters = FilterBar.init "rules-states-filters" |> FilterBar.setRule confirmed
      , stateViews = SavedViews.init "rules-states-views" |> SavedViews.setViews seededViews |> SavedViews.setActive (Just "All confirmed orders")
      , stateTable = Table.init "rules-states-table"
      }
    , Cmd.none
    )


newBench : String -> Rule -> List SavedViews.SavedView -> Maybe String -> Bench
newBench id rule views active =
    let
        builder =
            RuleBuilder.init id |> RuleBuilder.setRule rule
    in
    { builder = builder
    , filters = FilterBar.init (id ++ "-filters") |> FilterBar.setRule rule
    , views = SavedViews.init (id ++ "-views") |> SavedViews.setViews views |> SavedViews.setActive active
    , rule = RuleBuilder.rule builder
    }



-- RULES


condition : Int -> String -> Operator -> List String -> Rule
condition id field operator values =
    ConditionRule { id = id, field = field, operator = operator, values = values }


group : Int -> Combinator -> List Rule -> Rule
group id combinator children =
    GroupRule { id = id, combinator = combinator, negated = False, children = children }


{-| "Status is Confirmed and (Priority is Urgent or Total > 5000)"
-}
preloaded : Rule
preloaded =
    group 0
        All
        [ condition 1 "status" Is [ "confirmed" ]
        , group 2
            Any
            [ condition 3 "priority" Is [ "urgent" ]
            , condition 4 "total" GreaterThan [ "5000" ]
            ]
        ]


urgent : Rule
urgent =
    condition 1 "priority" Is [ "urgent" ]


confirmed : Rule
confirmed =
    condition 1 "status" Is [ "confirmed" ]


overdue : Rule
overdue =
    condition 1 "overdue" IsTrue []


unassigned : Rule
unassigned =
    condition 1 "owner" IsEmpty []


createdRecently : Rule
createdRecently =
    condition 1 "created" InLastDays [ "30" ]


large : Rule
large =
    condition 1 "total" GreaterThan [ "5000" ]


notCreatedRecently : Rule
notCreatedRecently =
    GroupRule
        { id = 0
        , combinator = All
        , negated = True
        , children = [ condition 1 "created" InLastDays [ "90" ] ]
        }


seededViews : List SavedViews.SavedView
seededViews =
    [ SavedViews.savedView "All confirmed orders" confirmed
        |> SavedViews.asDefault
    , SavedViews.savedView "Urgent orders" urgent
        |> SavedViews.withNote "Checked every morning by the order desk"
        |> SavedViews.asShared
        |> SavedViews.asLocked
    , SavedViews.savedView "Confirmed and urgent or large" preloaded
        |> SavedViews.withNote "The starting point of the workbench"
    , SavedViews.savedView "Not created in the last 90 days" notCreatedRecently
    , SavedViews.savedView "Rotterdam and Hamburg" (condition 1 "city" IsAnyOf [ "Rotterdam", "Hamburg" ]) |> SavedViews.asLocked
    ]


presets : List ( String, Rule )
presets =
    [ ( "Urgent", urgent )
    , ( "Confirmed", confirmed )
    , ( "Overdue", overdue )
    , ( "Unassigned", unassigned )
    , ( "Created in the last 30 days", createdRecently )
    , ( "Total over 5,000", large )
    ]


{-| Everything that can be wrong with a rule at once: a value that is not a
number, an empty text, dates the wrong way round, a field that does not exist,
an empty group and an operator that does not fit the field.
-}
invalidRule : Rule
invalidRule =
    group 0
        All
        [ condition 1 "total" GreaterThan [ "five thousand" ]
        , condition 2 "customer" Contains [ "" ]
        , condition 3 "created" Between [ "2026-10-01", "2026-09-01" ]
        , condition 4 "carrier" Is [ "dhl" ]
        , group 5 Any []
        , condition 6 "priority" GreaterThan [ "high" ]
        ]


narrowRule : Rule
narrowRule =
    group 0
        All
        [ condition 1 "city" IsAnyOf [ "Rotterdam", "Hamburg", "Gothenburg", "Oslo", "Copenhagen" ]
        , condition 2 "created" Between [ "2026-08-01", "2026-09-30" ]
        , condition 3 "lines" GreaterOrEqual [ "12" ]
        ]


{-| Long enough that the body of the dialog scrolls: in a dialog of the default
width every condition takes two lines.
-}
dialogStart : Rule
dialogStart =
    group 0
        All
        [ condition 1 "status" IsAnyOf [ "confirmed", "picking" ]
        , condition 2 "created" InLastDays [ "90" ]
        , group 3
            Any
            [ condition 4 "priority" Is [ "urgent" ]
            , condition 5 "total" GreaterOrEqual [ "6000" ]
            , condition 6 "lines" GreaterThan [ "20" ]
            ]
        , condition 7 "due" Before [ "2026-11-01" ]
        , condition 8 "city" IsNot [ "Oslo" ]
        , condition 9 "owner" IsNoneOf [ "Liam Chen" ]
        , condition 10 "customer" NotContains [ "Ltd" ]
        , condition 11 "warehouse" IsAnyOf [ "RTM", "HAM", "GOT", "CHI" ]
        , condition 12 "country" IsNoneOf [ "NO", "SE" ]
        ]


norwegianRule : Rule
norwegianRule =
    group 0
        All
        [ condition 1 "status" Is [ "confirmed" ]
        , condition 2 "city" Is [ "Oslo" ]
        ]


norwegianViews : List SavedViews.SavedView
norwegianViews =
    [ SavedViews.savedView "Haster" urgent |> SavedViews.asDefault
    , SavedViews.savedView "Bekreftet i Oslo" norwegianRule |> SavedViews.withNote "Gjennomgås hver uke"
    ]



-- FIELDS


orderFields : List (Rule.Field Types.Order)
orderFields =
    [ Rule.textField "customer" "Customer" .customer |> Rule.inGroup "Order"
    , Rule.choiceField "status" "Status" (statusChoices Locale.en) (.status >> statusValue) |> Rule.inGroup "Order"
    , Rule.choiceField "priority" "Priority" (priorityChoices Locale.en) (.priority >> priorityValue) |> Rule.inGroup "Order"
    , Rule.numberField "total" "Total" (.total >> Just) |> Rule.inGroup "Order"
    , Rule.numberField "lines" "Order lines" (.lines >> toFloat >> Just) |> Rule.inGroup "Order"
    , Rule.boolField "overdue" "Overdue" isOverdue |> Rule.inGroup "Order"
    , Rule.dateField "created" "Created" (.created >> Just) |> Rule.inGroup "Dates"
    , Rule.dateField "due" "Due date" (.due >> Just) |> Rule.inGroup "Dates"
    , Rule.dateField "delivered" "Delivered on" .delivered |> Rule.inGroup "Dates"
    , Rule.choiceField "owner" "Owner" ownerChoices (.owner >> Maybe.map Sample.ownerName >> Maybe.withDefault "") |> Rule.withOperators [ Rule.Is, Rule.IsNot, Rule.IsAnyOf, Rule.IsNoneOf ] |> Rule.inGroup "Handling"
    , Rule.choiceField "warehouse" "Warehouse" warehouseChoices (.warehouse >> Types.warehouseIdText) |> Rule.withOperators [ Rule.Is, Rule.IsNot, Rule.IsAnyOf, Rule.IsNoneOf ] |> Rule.inGroup "Handling"
    , Rule.choiceField "country" "Country" countryChoices (.country >> Types.countryCodeText) |> Rule.withOperators [ Rule.Is, Rule.IsNot, Rule.IsAnyOf, Rule.IsNoneOf ] |> Rule.inGroup "Delivery"
    , Rule.choiceField "city" "City" cityChoices .city |> Rule.withOperators [ Rule.Is, Rule.IsNot, Rule.IsAnyOf, Rule.IsNoneOf ] |> Rule.inGroup "Delivery"
    ]


{-| The same fields with Norwegian labels, for the example that shows the `Locale.nb`
locale: the labels of fields and choices are the application's own.
-}
norwegianFields : List (Rule.Field Types.Order)
norwegianFields =
    [ Rule.textField "customer" "Kunde" .customer |> Rule.inGroup "Ordre"
    , Rule.choiceField "status" "Status" (statusChoices Locale.nb) (.status >> statusValue) |> Rule.inGroup "Ordre"
    , Rule.choiceField "priority" "Prioritet" (priorityChoices Locale.nb) (.priority >> priorityValue) |> Rule.inGroup "Ordre"
    , Rule.numberField "total" "Totalsum" (.total >> Just) |> Rule.inGroup "Ordre"
    , Rule.boolField "overdue" "Forsinket" isOverdue |> Rule.inGroup "Ordre"
    , Rule.dateField "created" "Opprettet" (.created >> Just) |> Rule.inGroup "Ordre"
    , Rule.choiceField "city" "By" cityChoices .city |> Rule.withOperators [ Rule.Is, Rule.IsNot, Rule.IsAnyOf, Rule.IsNoneOf ] |> Rule.inGroup "Levering"
    ]


cityChoices : List Rule.Choice
cityChoices =
    Sample.cities
        |> List.sort
        |> List.map (\city -> { value = city, label = city })


countryChoices : List Rule.Choice
countryChoices =
    List.map (\country -> { value = Types.countryCodeText country.code, label = country.name }) Sample.countries


ownerChoices : List Rule.Choice
ownerChoices =
    List.map (\name -> { value = name, label = name }) Sample.owners


warehouseChoices : List Rule.Choice
warehouseChoices =
    List.map (\warehouse -> { value = Types.warehouseIdText warehouse.id, label = warehouse.name }) Sample.warehouses


statusChoices : Locale -> List Rule.Choice
statusChoices locale =
    List.map (\status -> { value = statusValue status, label = statusText locale status }) allOrderStatuses


priorityChoices : Locale -> List Rule.Choice
priorityChoices locale =
    List.map (\priority -> { value = priorityValue priority, label = priorityText locale priority }) allPriorities


statusValue : OrderStatus -> String
statusValue status =
    case status of
        Draft ->
            "draft"

        Confirmed ->
            "confirmed"

        Picking ->
            "picking"

        Shipped ->
            "shipped"

        Delivered ->
            "delivered"

        Cancelled ->
            "cancelled"


statusText : Locale -> OrderStatus -> String
statusText locale status =
    if locale == Locale.nb then
        case status of
            Draft ->
                "Utkast"

            Confirmed ->
                "Bekreftet"

            Picking ->
                "Plukkes"

            Shipped ->
                "Sendt"

            Delivered ->
                "Levert"

            Cancelled ->
                "Kansellert"

    else
        orderStatusLabel status


priorityValue : Priority -> String
priorityValue priority =
    case priority of
        Low ->
            "low"

        Normal ->
            "normal"

        High ->
            "high"

        Urgent ->
            "urgent"


priorityText : Locale -> Priority -> String
priorityText locale priority =
    if locale == Locale.nb then
        case priority of
            Low ->
                "Lav"

            Normal ->
                "Normal"

            High ->
                "Høy"

            Urgent ->
                "Haster"

    else
        priorityLabel priority


{-| Open and due before today. The rule builder cannot work this out from the
other fields, so the application offers it as a field of its own.
-}
isOverdue : Types.Order -> Bool
isOverdue order =
    order.status /= Delivered && order.status /= Cancelled && Date.compare order.due Sample.today == LT


{-| The conditions that take part in filtering (an incomplete one does not).
-}
completeConditions : List (Rule.Field row) -> Rule -> Int
completeConditions fields rule =
    case rule of
        ConditionRule c ->
            case Rule.fieldById fields c.field of
                Just field ->
                    if Rule.isComplete field c then
                        1

                    else
                        0

                Nothing ->
                    0

        GroupRule g ->
            List.sum (List.map (completeConditions fields) g.children)


countMatches : Rule -> Int
countMatches =
    countWith orderFields


countWith : List (Rule.Field Types.Order) -> Rule -> Int
countWith fields rule =
    let
        -- Given three arguments `matches` reads the rule once; giving it the row too
        -- (inside the lambda) would read the rule again for each of the 3,000 orders.
        keeps =
            Rule.matches Sample.today fields rule
    in
    List.foldl
        (\order n ->
            if keeps order then
                n + 1

            else
                n
        )
        0
        Sample.orders



-- UPDATE


type Source
    = FromBuilder
    | FromFilters
    | FromViews
    | FromPage


{-| Gives a rule to the components that did not make it. The one that made it
keeps its own state: setting its own rule would throw away its undo.
-}
syncRule : Source -> Rule -> Bench -> Bench
syncRule source rule bench =
    let
        builder =
            if source == FromBuilder then
                bench.builder

            else
                RuleBuilder.setRule rule bench.builder
    in
    { bench
        | builder = builder
        , filters =
            if source == FromFilters then
                bench.filters

            else
                FilterBar.setRule rule bench.filters
        , rule = RuleBuilder.rule builder
    }


{-| Applies a message to the three components. When it changed the rule, the
rule goes to the other two and the source is returned.
-}
updateBench : BenchMsg -> Bench -> ( Bench, Cmd BenchMsg, Maybe Source )
updateBench msg bench =
    case msg of
        BuilderMsg inner ->
            let
                ( builder, cmd ) =
                    RuleBuilder.update inner bench.builder
            in
            if RuleBuilder.rule builder /= RuleBuilder.rule bench.builder then
                ( syncRule FromBuilder (RuleBuilder.rule builder) { bench | builder = builder }
                , Cmd.map BuilderMsg cmd
                , Just FromBuilder
                )

            else
                ( { bench | builder = builder }, Cmd.map BuilderMsg cmd, Nothing )

        FiltersMsg inner ->
            let
                ( filters, cmd ) =
                    FilterBar.update inner bench.filters
            in
            if FilterBar.rule filters /= FilterBar.rule bench.filters then
                ( syncRule FromFilters (FilterBar.rule filters) { bench | filters = filters }
                , Cmd.map FiltersMsg cmd
                , Just FromFilters
                )

            else
                ( { bench | filters = filters }, Cmd.map FiltersMsg cmd, Nothing )

        NewViewAsked ->
            -- What a command or a shortcut does: the list opens with the save form.
            let
                ( views, cmd ) =
                    SavedViews.startSave bench.views
            in
            ( { bench | views = views }, Cmd.map ViewsMsg cmd, Nothing )

        ViewsMsg inner ->
            let
                ( views, cmd ) =
                    SavedViews.update inner bench.views
            in
            if SavedViews.revision views /= SavedViews.revision bench.views then
                -- the user applied a view or reset: load the rule of the active one
                ( syncRule FromViews
                    (SavedViews.active views |> Maybe.map .rule |> Maybe.withDefault Rule.emptyGroup)
                    { bench | views = views }
                , Cmd.map ViewsMsg cmd
                , Just FromViews
                )

            else
                ( { bench | views = views }, Cmd.map ViewsMsg cmd, Nothing )


{-| The rule of the workbench changed: run it. Typing in the rule builder waits
for a pause, a big data set takes its time, anything else is immediate.
-}
runRule : Source -> Model -> ( Model, Cmd Msg )
runRule source model =
    let
        rule =
            model.workbench.rule

        version =
            model.version + 1
    in
    if model.slow then
        -- a big data set: say so while it runs
        ( { model | counting = True, version = version }
        , Process.sleep 900 |> Task.perform (\_ -> Counted version)
        )

    else if source == FromBuilder then
        -- typing in the builder: run the rule when the user pauses
        ( { model | version = version }
        , Process.sleep 250 |> Task.perform (\_ -> Counted version)
        )

    else
        ( { model | applied = rule, matchCount = countMatches rule, counting = False, version = version }
        , Cmd.none
        )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        WorkbenchMsg inner ->
            let
                ( bench, cmd, changed ) =
                    updateBench inner model.workbench

                ( next, work ) =
                    case changed of
                        Just source ->
                            runRule source { model | workbench = bench }

                        Nothing ->
                            ( { model | workbench = bench }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map WorkbenchMsg cmd, work ] )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd )

        ResetAll ->
            runRule FromPage { model | workbench = syncRule FromPage Rule.emptyGroup model.workbench }

        SlowToggled on ->
            ( { model | slow = on }, Cmd.none )

        Counted version ->
            if version == model.version then
                ( { model
                    | applied = model.workbench.rule
                    , matchCount = countMatches model.workbench.rule
                    , counting = False
                  }
                , Cmd.none
                )

            else
                ( model, Cmd.none )

        EmptyMsg inner ->
            let
                ( state, cmd ) =
                    RuleBuilder.update inner model.empty
            in
            ( { model | empty = state }, Cmd.map EmptyMsg cmd )

        InvalidMsg inner ->
            let
                ( state, cmd ) =
                    RuleBuilder.update inner model.invalid
            in
            ( { model | invalid = state }, Cmd.map InvalidMsg cmd )

        CheckInvalid ->
            ( { model | invalid = RuleBuilder.showIssues model.invalid }, Cmd.none )

        HideInvalid ->
            ( { model | invalid = RuleBuilder.hideIssues model.invalid }, Cmd.none )

        NarrowMsg inner ->
            let
                ( state, cmd ) =
                    RuleBuilder.update inner model.narrow
            in
            ( { model
                | narrow = state
                , narrowCount =
                    if RuleBuilder.rule state /= RuleBuilder.rule model.narrow then
                        countMatches (RuleBuilder.rule state)

                    else
                        model.narrowCount
              }
            , Cmd.map NarrowMsg cmd
            )

        PlainMsg inner ->
            let
                ( state, cmd ) =
                    RuleBuilder.update inner model.plain
            in
            ( { model
                | plain = state
                , plainCount =
                    if RuleBuilder.rule state /= RuleBuilder.rule model.plain then
                        countMatches (RuleBuilder.rule state)

                    else
                        model.plainCount
              }
            , Cmd.map PlainMsg cmd
            )

        QuickMsg inner ->
            let
                ( state, cmd ) =
                    FilterBar.update inner model.quick
            in
            ( { model
                | quick = state
                , quickCount =
                    if FilterBar.rule state /= FilterBar.rule model.quick then
                        countMatches (FilterBar.rule state)

                    else
                        model.quickCount
              }
            , Cmd.map QuickMsg cmd
            )

        NoViewsMsg inner ->
            let
                ( state, cmd ) =
                    SavedViews.update inner model.noViews
            in
            ( { model | noViews = state }, Cmd.map NoViewsMsg cmd )

        DialogOpened ->
            let
                ( dialog, cmd ) =
                    Modal.open "rules-dialog-open" model.dialog
            in
            -- the dialog works on a copy of the rule
            ( { model
                | dialog = dialog
                , draft =
                    model.draft
                        |> RuleBuilder.setRule model.dialogRule
                        |> RuleBuilder.hideIssues
              }
            , Cmd.map DialogMsg cmd
            )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    Modal.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd )

        DraftMsg inner ->
            let
                ( state, cmd ) =
                    RuleBuilder.update inner model.draft
            in
            ( { model | draft = state }, Cmd.map DraftMsg cmd )

        DialogApplied ->
            let
                edited =
                    RuleBuilder.rule model.draft
            in
            if List.isEmpty (Rule.validate Locale.en orderFields edited) then
                let
                    ( dialog, cmd ) =
                        Modal.close model.dialog
                in
                ( { model | dialog = dialog, dialogRule = edited, dialogCount = countMatches edited }
                , Cmd.map DialogMsg cmd
                )

            else
                ( { model | draft = RuleBuilder.showIssues model.draft }, Cmd.none )

        DialogCancelled ->
            let
                ( dialog, cmd ) =
                    Modal.close model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd )

        NorwegianMsg inner ->
            let
                ( bench, cmd, changed ) =
                    updateBench inner model.norwegian
            in
            ( { model
                | norwegian = bench
                , norwegianCount =
                    case changed of
                        Just _ ->
                            countWith norwegianFields bench.rule

                        Nothing ->
                            model.norwegianCount
              }
            , Cmd.map NorwegianMsg cmd
            )

        StatePicked value ->
            ( { model | demo = States.choose value model.demo }, Cmd.none )

        StateRetry ->
            ( { model | demo = States.retrying model.demo }, Pretend.later StateRetryDone )

        StateRetryDone ->
            ( { model | demo = States.retryDone model.demo }, Cmd.none )

        StateBuilderMsg inner ->
            let
                ( state, cmd ) =
                    RuleBuilder.update inner model.stateBuilder
            in
            ( { model | stateBuilder = state }, Cmd.map StateBuilderMsg cmd )

        StateFiltersMsg inner ->
            let
                ( state, cmd ) =
                    FilterBar.update inner model.stateFilters
            in
            ( { model | stateFilters = state }, Cmd.map StateFiltersMsg cmd )

        StateViewsMsg inner ->
            let
                ( state, cmd ) =
                    SavedViews.update inner model.stateViews
            in
            ( { model | stateViews = state }, Cmd.map StateViewsMsg cmd )

        StateTableMsg inner ->
            let
                ( state, cmd ) =
                    Table.update inner model.stateTable
            in
            ( { model | stateTable = state }, Cmd.map StateTableMsg cmd )


subscriptions : Model -> Sub Msg
subscriptions _ =
    Sub.none



-- VIEW


view : Config.Config -> Locale -> Model -> Html Msg
view playground locale model =
    Doc.overlayHost
        { attributes = []
        , page =
            [ Doc.configuredPage playground
                { title = "Rules and filters"
                , description = "Rules that filter data: a rule builder with groups and conditions, a filter bar with quick filters above a table, and saved views. All three edit the same data model (Klar.Rule), which the application runs with Rule.matches."
                }
                [ workbench playground locale model
                , ruleBuilders playground locale model
                , filterBars playground locale model
                , savedViews playground locale model
                , remoteStates playground locale model
                , norwegian playground model
                , api playground
                ]
            ]
        , overlays = [ viewDialog playground locale model ]
        }


viewDialog : Config.Config -> Locale -> Model -> Overlay Msg
viewDialog playground locale model =
    Modal.view DialogMsg
        (Options.klarModal playground
            (List.concat
                [ Config.keep playground "Modal" "subtitle" (Modal.subtitle "Orders to review this week")
                , Config.keep playground "Modal" "settings" (Modal.settings (Settings.default |> Settings.withLocale locale))
                , Config.keep playground
                    "Modal"
                    "footer"
                    (Modal.footer
                        [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "onClick" (Button.onClick DialogCancelled) ])) "Cancel"
                        , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "primary" Button.primary, Config.keep playground "Button" "onClick" (Button.onClick DialogApplied) ])) "Apply rule"
                        ]
                    )
                ]
            )
        )
        model.dialog
        "Edit rule"
        [ RuleBuilder.view DraftMsg
            (Options.klarRuleBuilder playground
                (List.concat
                    [ Config.keep playground "RuleBuilder" "fields" (RuleBuilder.fields orderFields)
                    , Config.keep playground "RuleBuilder" "settings" (RuleBuilder.settings (Settings.withLocale locale Sample.settings))
                    , Config.keep playground "RuleBuilder" "ariaLabel" (RuleBuilder.ariaLabel "Rule for the review list")
                    ]
                )
            )
            model.draft
        ]


{-| Saved views and the filter bar above the rule builder, all editing one rule.
The views button sits above the bar rather than next to it: side by side the bar
gets a narrow column (and runs off a phone screen).
-}
viewBench :
    Config.Config
    ->
        { toMsg : BenchMsg -> Msg
        , locale : Locale
        , fields : List (Rule.Field Types.Order)
        , quick : List ( String, Rule )
        , matchCount : Int
        , counting : Bool
        , label : String
        }
    -> Bench
    -> Html Msg
viewBench playground options bench =
    Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 4) ]))
        [ Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3), Config.keep playground "Layout" "alignStart" Layout.alignStart ]))
            [ Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "alignCenter" Layout.alignCenter ]))
                [ SavedViews.view (ViewsMsg >> options.toMsg)
                    (Options.klarSavedViews playground
                        (List.concat
                            [ Config.keep playground "SavedViews" "currentRule" (SavedViews.currentRule bench.rule)
                            , Config.keep playground "SavedViews" "shareable" SavedViews.shareable
                            , Config.keep playground "SavedViews" "size" (SavedViews.size Theme.Small)
                            , Config.keep playground "SavedViews" "settings" (SavedViews.settings (Settings.withLocale options.locale Settings.default))
                            ]
                        )
                    )
                    bench.views
                , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "ghost" Button.ghost, Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "onClick" (Button.onClick (options.toMsg NewViewAsked)) ])) "New view ..."
                ]
            , FilterBar.view (FiltersMsg >> options.toMsg)
                (Options.klarFilterBar playground
                    (List.concat
                        [ Config.keep playground "FilterBar" "fields" (FilterBar.fields options.fields)
                        , Config.keep playground "FilterBar" "quick" (FilterBar.quick options.quick)
                        , Config.keep playground "FilterBar" "settings" (FilterBar.settings (Settings.withLocale options.locale Sample.settings))
                        ]
                    )
                )
                bench.filters
            ]
        , RuleBuilder.view (BuilderMsg >> options.toMsg)
            (Options.klarRuleBuilder playground
                (List.concat
                    [ Config.keep playground "RuleBuilder" "fields" (RuleBuilder.fields options.fields)
                    , Config.keep playground
                        "RuleBuilder"
                        "matchCount"
                        (RuleBuilder.matchCount
                            (Config.remote playground
                                "RuleBuilder"
                                "matchCount"
                                (if options.counting then
                                    -- the old count stays, dimmed, while the new one is worked out
                                    Remote.refresh (Remote.Loaded options.matchCount)

                                 else
                                    Remote.Loaded options.matchCount
                                )
                            )
                        )
                    , Config.keep playground "RuleBuilder" "totalCount" (RuleBuilder.totalCount (List.length Sample.orders))
                    , Config.keep playground "RuleBuilder" "settings" (RuleBuilder.settings (Settings.withLocale options.locale Sample.settings))
                    , Config.keep playground "RuleBuilder" "json" RuleBuilder.json
                    , Config.keep playground "RuleBuilder" "importJson" RuleBuilder.importJson
                    , Config.keep playground "RuleBuilder" "ariaLabel" (RuleBuilder.ariaLabel options.label)
                    ]
                )
            )
            bench.builder
        ]


{-| The number of sample orders as the page writes it: "3,000".
-}
orderCount : String
orderCount =
    Format.int Locale.en (List.length Sample.orders)


workbench : Config.Config -> Locale -> Model -> Html Msg
workbench playground locale model =
    Doc.configuredSection playground
        [ "RuleBuilder", "FilterBar", "SavedViews" ]
        "Workbench"
        ("Saved views, the filter bar and the rule builder edit one and the same rule, and the table of "
            ++ orderCount
            ++ " orders is filtered with Rule.matches as you go. Change the rule in one place and the others follow. A view is marked “modified” when the rule is no longer the same as the saved one."
        )
        [ Doc.configuredExample playground
            [ "RuleBuilder", "FilterBar", "SavedViews", "Rule" ]
            { title = orderCount ++ " orders, one rule"
            , description = Just "Preloaded: Status is Confirmed and (Priority is Urgent or Total > 5000). The application runs the rule a quarter of a second after you stop typing; switch on the slow count to see the refreshing count (the old number, dimmed, with a spinner) that a large data set gives. A condition that is not complete yet shows as a dashed chip in the filter bar and does not filter. “Show JSON” and “Import JSON” in the toolbar of the rule builder take the rule out and in as JSON."
            , code = Just workbenchCode
            }
            (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 4) ]))
                [ viewBench playground
                    { toMsg = WorkbenchMsg
                    , locale = locale
                    , fields = orderFields
                    , quick = presets
                    , matchCount = model.matchCount
                    , counting = model.counting
                    , label = "Rule for the order list"
                    }
                    model.workbench
                , Checkbox.view
                    (Options.klarCheckbox playground
                        (List.concat
                            [ Config.keep playground "Checkbox" "id" (Checkbox.id "rules-slow-count")
                            , Config.keep playground "Checkbox" "label" (Checkbox.label "Simulate a slow count (large data set)")
                            , Config.keep playground "Checkbox" "hint" (Checkbox.hint "The rule runs 0.9 seconds after the last change; meanwhile the rule builder keeps the old count, dimmed, and the table is dimmed too.")
                            , Config.keep playground "Checkbox" "checked" (Checkbox.checked model.slow)
                            , Config.keep playground "Checkbox" "onCheck" (Checkbox.onCheck SlowToggled)
                            ]
                        )
                    )
                , Html.Lazy.lazy4 (viewTable playground) locale model.applied model.counting model.table
                ]
            )
        ]


{-| The table filters its 3,000 rows with the rule in `view`; rendering it
lazily keeps typing in the builder fast (it is redrawn when the applied rule,
the counting flag or the table's own state changes, not on every keystroke
elsewhere).
-}
viewTable : Config.Config -> Locale -> Rule -> Bool -> Table.State OrderId -> Html Msg
viewTable playground locale applied counting table =
    Table.view TableMsg
        (Options.klarTable playground
            (List.concat
                [ Config.keep playground "Table" "columns" (Table.columns orderColumns)
                , Config.keep playground
                    "Table"
                    "remote"
                    (Table.remote
                        (Config.remote playground
                            "Table"
                            "remote"
                            (if counting then
                                Remote.refresh (Remote.Loaded Sample.orders)

                             else
                                Remote.Loaded Sample.orders
                            )
                        )
                    )
                , Config.keep playground "Table" "rowId" (Table.rowId orderRows .id)
                , Config.keep playground "Table" "rowFilter" (Table.rowFilter (Rule.matches Sample.today orderFields applied))
                , Config.keep playground "Table" "activeExternalFilters" (Table.activeExternalFilters (completeConditions orderFields applied))
                , Config.keep playground "Table" "onResetFilters" (Table.onResetFilters ResetAll)
                , Config.keep playground "Table" "ariaLabel" (Table.ariaLabel "Orders")
                , Config.keep playground "Table" "settings" (Table.settings (Settings.withLocale locale Settings.default))
                , Config.keep playground "Table" "maxHeight" (Table.maxHeight 420)
                , Config.keep playground "Table" "pageSizes" (Table.pageSizes [ 25, 50, 100 ])
                ]
            )
        )
        table


orderColumns : List (Table.Column Types.Order Msg)
orderColumns =
    [ Table.text (Table.columnId "id") "Order" (.id >> Types.orderIdText) [ Table.width 100 ]
    , Table.text (Table.columnId "customer") "Customer" .customer [ Table.minWidth 180 ]
    , Table.badge (Table.columnId "status") "Status" (\order -> ( Labels.statusTone order.status, orderStatusLabel order.status )) [ Table.width 124 ]
    , Table.status (Table.columnId "priority") "Priority" (\order -> ( Labels.priorityTone order.priority, priorityLabel order.priority )) [ Table.width 100 ]
    , Table.text (Table.columnId "owner") "Owner" (.owner >> Maybe.map Sample.ownerName >> Maybe.withDefault "") [ Table.width 130 ]
    , Table.int (Table.columnId "lines") "Lines" .lines [ Table.width 80 ]
    , Table.float (Table.columnId "total") "Total" 2 .total [ Table.width 112 ]
    , Table.date (Table.columnId "created") "Created" .created [ Table.width 112 ]
    , Table.date (Table.columnId "due") "Due" .due [ Table.width 112 ]
    ]


workbenchCode : String
workbenchCode =
    """-- the fields: what a rule can talk about, and how to read it from an order
orderFields : List (Rule.Field Order)
orderFields =
    [ Rule.textField "customer" "Customer" .customer
    , Rule.choiceField "status" "Status" statusChoices (.status >> statusValue)
    , Rule.numberField "total" "Total" (.total >> Just)
    , Rule.boolField "overdue" "Overdue" isOverdue
    , Rule.dateField "created" "Created" (.created >> Just)
    ]

countMatches : Rule -> Int
countMatches rule =
    List.length (List.filter (Rule.matches today orderFields rule) orders)

-- one rule in the model; whoever changed it hands it on to the others
BuilderMsg m ->
    let
        ( builder, cmd ) =
            RuleBuilder.update m model.builder
    in
    if RuleBuilder.rule builder /= RuleBuilder.rule model.builder then
        let
            rule =
                RuleBuilder.rule builder
        in
        ( { model
            | builder = builder
            , filters = FilterBar.setRule rule model.filters
            , rule = rule
            , matches = countMatches rule
          }
        , Cmd.map BuilderMsg cmd
        )

    else
        ( { model | builder = builder }, Cmd.map BuilderMsg cmd )

-- FiltersMsg is the same the other way round

ViewsMsg m ->
    let
        ( views, cmd ) =
            SavedViews.update m model.views
    in
    if SavedViews.revision views /= SavedViews.revision model.views then
        -- the user applied a view: load its rule into the other components
        let
            rule =
                SavedViews.active views |> Maybe.map .rule |> Maybe.withDefault Rule.emptyGroup
        in
        ( { model
            | views = views
            , builder = RuleBuilder.setRule rule model.builder
            , filters = FilterBar.setRule rule model.filters
            , rule = rule
            , matches = countMatches rule
          }
        , Cmd.map ViewsMsg cmd
        )

    else
        ( { model | views = views }, Cmd.map ViewsMsg cmd )

SavedViews.view ViewsMsg [ SavedViews.currentRule model.rule ] model.views

RuleBuilder.view BuilderMsg
    [ RuleBuilder.fields orderFields
    , RuleBuilder.matchCount model.matches -- a Remote Int: Remote.refresh keeps the old count while counting
    , RuleBuilder.totalCount (List.length orders)
    , RuleBuilder.settings model.settings
    , RuleBuilder.json
    , RuleBuilder.importJson
    ]
    model.builder

Table.view TableMsg
    [ Table.columns columns
    , Table.remote (Remote.refresh (Remote.Loaded orders)) -- dimmed while counting
    , Table.rowFilter (Rule.matches today orderFields model.rule)
    , Table.activeExternalFilters (Rule.conditionCount model.rule)
    , Table.onResetFilters ResetAll
    ]
    model.table"""


ruleBuilders : Config.Config -> Locale -> Model -> Html Msg
ruleBuilders playground locale model =
    Doc.configuredSection playground
        [ "RuleBuilder", "Rule" ]
        "Rule builder"
        "A tree of groups and conditions, drawn with thin gray lines. A group is “All” (and) or “Any” (or) of its conditions and can be turned around with “Not”; the three-dot menu of a group moves, duplicates and removes it, and a group can be collapsed to one line. The field picker searches and groups the fields; the value editor follows the field type and the operator. Keyboard: Tab moves through every control. Enter, Space or ArrowDown opens a picker, type to search, Enter chooses. All and Any switch with the arrow keys. Enter in a value field does nothing, and Delete or Backspace never removes a condition: use the Remove button, and take it back with “Undo”."
        [ Doc.configuredExample playground
            [ "RuleBuilder", "Rule" ]
            { title = "Empty rule"
            , description = Just "Without conditions the rule lets every row through. “Condition” adds a condition on the first field and moves focus to its field picker; “Group” adds a subgroup with one condition. Groups nest at most three levels here (maxDepth)."
            , code = Just emptyCode
            }
            (RuleBuilder.view EmptyMsg
                (Options.klarRuleBuilder playground
                    (List.concat
                        [ Config.keep playground "RuleBuilder" "fields" (RuleBuilder.fields orderFields)
                        , Config.keep playground "RuleBuilder" "settings" (RuleBuilder.settings (Settings.withLocale locale Sample.settings))
                        , Config.keep playground "RuleBuilder" "maxDepth" (RuleBuilder.maxDepth 3)
                        ]
                    )
                )
                model.empty
            )
        , Doc.configuredExample playground
            [ "RuleBuilder", "Rule" ]
            { title = "Issues are shown on the rule"
            , description = Just "Rule.validate runs all the time. A condition shows its issues once the user has tried to fill it in, or when the application asks for it with RuleBuilder.showIssues (here at start-up and with “Check the rule”); RuleBuilder.hideIssues takes them away again until the user touches a condition. An unknown field and a condition that does not fit its field typically come from old JSON."
            , code = Just invalidCode
            }
            (RuleBuilder.view InvalidMsg
                (Options.klarRuleBuilder playground
                    (List.concat
                        [ Config.keep playground "RuleBuilder" "fields" (RuleBuilder.fields orderFields)
                        , Config.keep playground "RuleBuilder" "settings" (RuleBuilder.settings (Settings.withLocale locale Sample.settings))
                        , Config.keep playground
                            "RuleBuilder"
                            "actions"
                            (RuleBuilder.actions
                                [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "icon" (Button.icon Icon.clipboardCheck), Config.keep playground "Button" "onClick" (Button.onClick CheckInvalid) ])) "Check the rule"
                                , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "ghost" Button.ghost, Config.keep playground "Button" "icon" (Button.icon Icon.eyeOff), Config.keep playground "Button" "onClick" (Button.onClick HideInvalid) ])) "Hide issues"
                                ]
                            )
                        ]
                    )
                )
                model.invalid
            )
        , Doc.configuredExample playground
            [ "RuleBuilder", "Rule" ]
            { title = "Narrow space and long lists"
            , description =
                Just
                    ("The rows wrap neatly when space is tight: values go to the next line, the buttons stay fixed on the right. City has "
                        ++ String.fromInt (List.length cityChoices)
                        ++ " choices and Country "
                        ++ String.fromInt (List.length countryChoices)
                        ++ ", and “is any of” uses a multi-select with search."
                    )
            , code = Just narrowCode
            }
            -- as many columns as fit (two from about 520px): on a phone the
            -- text goes under the builder, which then has the whole width
            (Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 250), Config.keep playground "Layout" "gap" (Layout.gap 4) ]))
                [ RuleBuilder.view NarrowMsg
                    (Options.klarRuleBuilder playground
                        (List.concat
                            [ Config.keep playground "RuleBuilder" "fields" (RuleBuilder.fields orderFields)
                            , Config.keep playground "RuleBuilder" "settings" (RuleBuilder.settings (Settings.withLocale locale Sample.settings))
                            , Config.keep playground "RuleBuilder" "matchCount" (RuleBuilder.matchCount (Config.remote playground "RuleBuilder" "matchCount" (Remote.Loaded model.narrowCount)))
                            ]
                        )
                    )
                    model.narrow
                , Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2) ]))
                    [ Text.subheading "What the rule says"
                    , Text.paragraph (Rule.describe locale orderFields (RuleBuilder.rule model.narrow))
                    , Text.caption "The summary is made by Rule.describe and is the same sentence that the rule builder shows at the bottom."
                    ]
                ]
            )
        , Doc.configuredExample playground
            [ "RuleBuilder", "Rule" ]
            { title = "Without negation"
            , description = Just "noNegation leaves out the \"Not\" checkbox of the groups, for an application whose rules cannot be negated (its storage or its server has no \"not\"). \"All\" and \"Any\", nested groups and the negative operators of a condition (\"is not\", \"is none of\") stay."
            , code = Just plainCode
            }
            (RuleBuilder.view PlainMsg
                (Options.klarRuleBuilder playground
                    (List.concat
                        [ Config.keep playground "RuleBuilder" "fields" (RuleBuilder.fields orderFields)
                        , Config.keep playground "RuleBuilder" "settings" (RuleBuilder.settings (Settings.withLocale locale Sample.settings))
                        , Config.keep playground "RuleBuilder" "noNegation" RuleBuilder.noNegation
                        , Config.keep playground "RuleBuilder" "matchCount" (RuleBuilder.matchCount (Config.remote playground "RuleBuilder" "matchCount" (Remote.Loaded model.plainCount)))
                        ]
                    )
                )
                model.plain
            )
        , Doc.configuredExample playground
            [ "Rule" ]
            { title = "In a dialog that scrolls"
            , description = Just "The rule is edited on a copy and taken into use with “Apply rule”; if it is not valid, all issues are shown instead. The pickers open above the scrolling body of the dialog and are not cut off by it, and Escape in a picker closes only the picker."
            , code = Just dialogCode
            }
            (Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3), Config.keep playground "Layout" "alignCenter" Layout.alignCenter, Config.keep playground "Layout" "wrap" Layout.wrap ]))
                [ Options.buttonView playground
                    (Options.klarButton playground
                        (List.concat
                            [ Config.keep playground "Button" "id" (Button.id "rules-dialog-open")
                            , Config.keep playground "Button" "icon" (Button.icon Icon.edit)
                            , Config.keep playground "Button" "onClick" (Button.onClick DialogOpened)
                            ]
                        )
                    )
                    "Edit rule ..."
                , Text.secondary
                    (Rule.describe locale orderFields model.dialogRule
                        ++ " ("
                        ++ ordersText locale model.dialogCount
                        ++ ")"
                    )
                ]
            )
        ]


ordersText : Locale -> Int -> String
ordersText locale n =
    Format.int locale n ++ " " ++ Format.plural locale n { one = "order", other = "orders" }


emptyCode : String
emptyCode =
    """RuleBuilder.view EmptyMsg
    [ RuleBuilder.fields orderFields
    , RuleBuilder.settings model.settings
    , RuleBuilder.maxDepth 3
    ]
    model.empty"""


invalidCode : String
invalidCode =
    """-- show all issues now, for example when the user tries to save
{ model | rules = RuleBuilder.showIssues model.rules }

-- hide them again until the user touches a condition, for example after saving
{ model | rules = RuleBuilder.hideIssues model.rules }

-- the issues themselves, one for each node that has a problem
RuleBuilder.issues locale orderFields model.rules  -- List Rule.Problem, one for each node

-- move the focus to the first one, so a Save never leaves the user on a button
RuleBuilder.focusIssue orderFields model.rules |> Cmd.map RulesMsg"""


narrowCode : String
narrowCode =
    """RuleBuilder.view NarrowMsg
    [ RuleBuilder.fields orderFields
    , RuleBuilder.matchCount (Remote.Loaded (List.length matching))
    ]
    model.narrow

-- the rule as a sentence, such as: City is any of Rotterdam, Hamburg, ...
Rule.describe locale orderFields (RuleBuilder.rule model.narrow)"""


plainCode : String
plainCode =
    """RuleBuilder.view PlainMsg
    [ RuleBuilder.fields orderFields
    , RuleBuilder.noNegation
    ]
    model.plain"""


dialogCode : String
dialogCode =
    """DialogOpened ->
    let
        ( dialog, cmd ) =
            Modal.open "edit-rule-button" model.dialog
    in
    -- work on a copy
    ( { model
        | dialog = dialog
        , draft = RuleBuilder.setRule model.rule model.draft |> RuleBuilder.hideIssues
      }
    , Cmd.map DialogMsg cmd
    )

DialogApplied ->
    let
        edited =
            RuleBuilder.rule model.draft
    in
    if List.isEmpty (Rule.validate locale orderFields edited) then
        let
            ( dialog, cmd ) =
                Modal.close model.dialog
        in
        ( { model | dialog = dialog, rule = edited }, Cmd.map DialogMsg cmd )

    else
        ( { model | draft = RuleBuilder.showIssues model.draft }, Cmd.none )"""


filterBars : Config.Config -> Locale -> Model -> Html Msg
filterBars playground locale model =
    Doc.configuredSection playground
        [ "FilterBar" ]
        "Filter bar"
        "Quick filters above a table: the active conditions as chips, “Add filter” opens a small editor (field, operator, value), and ready-made filters as toggle pills. The filters are an ordinary Rule (an “all of” group), so they can be given to Rule.matches or opened in the rule builder. Keyboard: Tab moves through the pills and buttons, and the chips are one tab stop: ArrowLeft and ArrowRight move along them, Home and End jump, Enter on a condition chip opens it, Delete removes a chip; in the editor, Enter in a text or number field applies the filter, Ctrl+Enter (Cmd+Enter) applies it from any control, and Escape closes the editor and gives focus back. Removing a chip or “Clear all” can be undone."
        [ Doc.configuredExample playground
            [ "FilterBar" ]
            { title = "Quick filters and match count"
            , description = Just "Click a chip to change it. An incomplete condition is shown dashed and does not filter."
            , code = Just filterCode
            }
            (FilterBar.view QuickMsg
                (Options.klarFilterBar playground
                    (List.concat
                        [ Config.keep playground "FilterBar" "fields" (FilterBar.fields orderFields)
                        , Config.keep playground "FilterBar" "quick" (FilterBar.quick presets)
                        , Config.keep playground "FilterBar" "matchCount" (FilterBar.matchCount (Config.remote playground "FilterBar" "matchCount" (Remote.Loaded model.quickCount)))
                        , Config.keep playground "FilterBar" "totalCount" (FilterBar.totalCount (List.length Sample.orders))
                        , Config.keep playground "FilterBar" "settings" (FilterBar.settings (Settings.withLocale locale Sample.settings))
                        ]
                    )
                )
                model.quick
            )
        ]


filterCode : String
filterCode =
    """FilterBar.view FiltersMsg
    [ FilterBar.fields orderFields
    , FilterBar.quick [ ( "Urgent", urgent ), ( "Confirmed", confirmed ) ]
    , FilterBar.matchCount (Remote.Loaded (List.length matching))
    , FilterBar.totalCount (List.length orders)
    , FilterBar.settings model.settings
    ]
    model.filters

List.filter (Rule.matches today orderFields (FilterBar.rule model.filters)) orders"""


savedViews : Config.Config -> Locale -> Model -> Html Msg
savedViews playground locale model =
    Doc.configuredSection playground
        [ "SavedViews" ]
        "Saved views"
        "A dropdown button with named rules. Applying a view goes through the application: it compares SavedViews.revision before and after update and loads the rule of SavedViews.active. The component stores nothing, and without ports there is no local storage, so the application keeps SavedViews.views where it keeps the user's settings. Keyboard: ArrowDown on the button opens the list, ArrowUp, ArrowDown, Home and End move between the views, Enter applies the view that has focus, and Escape cancels a rename, a deletion or a save and otherwise closes the list."
        [ Doc.configuredExample playground
            [ "SavedViews" ]
            { title = "No saved views yet"
            , description = Just "The name must be filled in and must not exist already (upper and lower case count as the same). Deleting is confirmed on the row, not in a dialog."
            , code = Just savedViewsCode
            }
            (Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3), Config.keep playground "Layout" "alignCenter" Layout.alignCenter, Config.keep playground "Layout" "wrap" Layout.wrap ]))
                [ SavedViews.view NoViewsMsg
                    (Options.klarSavedViews playground
                        (List.concat
                            [ Config.keep playground "SavedViews" "currentRule" (SavedViews.currentRule (FilterBar.rule model.quick))
                            , Config.keep playground "SavedViews" "settings" (SavedViews.settings (Settings.withLocale locale Settings.default))
                            ]
                        )
                    )
                    model.noViews
                , Text.muted
                    ("Saves the filter from the example above: "
                        ++ Rule.describe locale orderFields (FilterBar.rule model.quick)
                    )
                ]
            )
        ]


savedViewsCode : String
savedViewsCode =
    """SavedViews.view ViewsMsg
    [ SavedViews.currentRule (FilterBar.rule model.filters) ]
    model.views

SavedViews.views model.views   -- List SavedView, to store them
SavedViews.active model.views  -- Maybe SavedView"""


remoteStates : Config.Config -> Locale -> Model -> Html Msg
remoteStates playground locale model =
    let
        count =
            countMatches confirmed

        settings =
            Settings.withLocale locale Sample.settings
    in
    Doc.configuredSection playground
        [ "RuleBuilder", "FilterBar", "SavedViews", "Table" ]
        "States of remote data"
        "The match counts, the list of saved views and the table all take a Remote. Each has the six states: data, loading, failed (with Try again), empty, refreshing and old data."
        [ Doc.configuredExample playground
            [ "RuleBuilder", "FilterBar", "SavedViews", "Table" ]
            { title = "Match count, saved views and table in every state"
            , description = Just ("One picker drives all four. " ++ States.describe model.demo.mode ++ " The count is a Remote Int: loading shows a placeholder, failed shows the problem with Try again, empty is a count of 0.")
            , code = Just statesCode
            }
            (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 4) ]))
                [ States.picker StatePicked model.demo.mode
                , SavedViews.view StateViewsMsg
                    (Options.klarSavedViews playground
                        [ SavedViews.currentRule confirmed
                        , SavedViews.size Theme.Small
                        , SavedViews.settings (Settings.withLocale locale Settings.default)
                        , SavedViews.remote (States.remote locale model.demo () ())
                        , SavedViews.onRetry StateRetry
                        ]
                    )
                    model.stateViews
                , FilterBar.view StateFiltersMsg
                    (Options.klarFilterBar playground
                        [ FilterBar.fields orderFields
                        , FilterBar.quick presets
                        , FilterBar.matchCount (States.remote locale model.demo 0 count)
                        , FilterBar.totalCount (List.length Sample.orders)
                        , FilterBar.onRetry StateRetry
                        , FilterBar.settings settings
                        ]
                    )
                    model.stateFilters
                , RuleBuilder.view StateBuilderMsg
                    (Options.klarRuleBuilder playground
                        [ RuleBuilder.fields orderFields
                        , RuleBuilder.matchCount (States.remote locale model.demo 0 count)
                        , RuleBuilder.totalCount (List.length Sample.orders)
                        , RuleBuilder.onRetry StateRetry
                        , RuleBuilder.settings settings
                        ]
                    )
                    model.stateBuilder
                , Table.view StateTableMsg
                    (Options.klarTable playground
                        [ Table.columns orderColumns
                        , Table.remote (States.remote locale model.demo [] (List.take 8 Sample.orders))
                        , Table.onRetry StateRetry
                        , Table.rowId orderRows .id
                        , Table.ariaLabel "Orders in every state"
                        , Table.settings (Settings.withLocale locale Settings.default)
                        ]
                    )
                    model.stateTable
                ]
            )
        ]


statesCode : String
statesCode =
    """SavedViews.view ViewsMsg
    [ SavedViews.remote model.storedViews, SavedViews.onRetry Reload ]
    model.views

FilterBar.view FiltersMsg
    [ FilterBar.matchCount model.count, FilterBar.onRetry Reload ]
    model.filters

RuleBuilder.view BuilderMsg
    [ RuleBuilder.matchCount model.count, RuleBuilder.onRetry Reload ]
    model.builder

Table.view TableMsg
    [ Table.remote model.orders, Table.onRetry Reload ]
    model.table

-- model.count : Remote Int. Remote.refresh keeps the old number, dimmed;
-- Remote.refreshWith ... (Err problem) keeps it marked as old data."""


norwegian : Config.Config -> Model -> Html Msg
norwegian playground model =
    Doc.configuredSection playground
        [ "RuleBuilder", "FilterBar", "SavedViews" ]
        "Norwegian"
        "All three components have built-in text in English and Norwegian (locale). The labels of fields, choices and views come from the application; here they are Norwegian too."
        [ Doc.configuredExample playground
            [ "RuleBuilder", "FilterBar", "SavedViews", "Rule" ]
            { title = "Locale Nb"
            , description = Nothing
            , code = Just norwegianCode
            }
            (viewBench playground
                { toMsg = NorwegianMsg
                , locale = Locale.nb
                , fields = norwegianFields
                , quick = [ ( "Haster", urgent ) ]
                , matchCount = model.norwegianCount
                , counting = False
                , label = "Regel for ordrelisten"
                }
                model.norwegian
            )
        ]


norwegianCode : String
norwegianCode =
    """RuleBuilder.view NorwegianMsg
    [ RuleBuilder.settings (Settings.withLocale Locale.nb model.settings)
    , RuleBuilder.fields norwegianFields
    ]
    model.norwegian

norwegianFields : List (Rule.Field Order)
norwegianFields =
    [ Rule.textField "customer" "Kunde" .customer
    , Rule.numberField "total" "Totalsum" (.total >> Just)
    , Rule.dateField "created" "Opprettet" (.created >> Just)
    ]"""


api : Config.Config -> Html Msg
api playground =
    Doc.configuredSection playground
        [ "Rule" ]
        "API"
        "The rule builder and the filter bar are stateful components (init, update, view) that hold the rule; the application reads it with rule and reacts by comparing before and after update. There are no out-messages."
        [ Doc.example { title = "Klar.Rule", description = Just "The rule as plain data, with no HTML: the components edit it and the application runs it.", code = Nothing }
            (Doc.reference [ "Klar.Rule" ])
        , Doc.example { title = "Klar.RuleBuilder", description = Nothing, code = Nothing }
            (Doc.reference [ "Klar.RuleBuilder" ])
        , Doc.example { title = "Klar.FilterBar", description = Nothing, code = Nothing }
            (Doc.reference [ "Klar.FilterBar" ])
        , Doc.example { title = "Klar.SavedViews", description = Nothing, code = Nothing }
            (Doc.reference [ "Klar.SavedViews" ])
        ]
