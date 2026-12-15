module Page.Student exposing (Model, Msg, init, update, view)

{-| One student: the header with the name and the status, the medical marker, and the Overview
(identityItems, contact, guardians). A limited view (a teacher who does not teach the student) has
no contact data, guardians, notes or medical note. More tabs arrive with later slices.
-}

import Api
import Api.People exposing (GuardianRef, Student, Trail)
import Context exposing (Context)
import Copy
import Copy.People as People
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.AuditLog as AuditLog
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Popover as Popover
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Time
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , student : Remote Student
    , medical : Popover.State
    , guardians : Table.State Int
    , tabs : Tabs.State Tab
    }


type Tab
    = OverviewTab
    | HistoryTab


type Msg
    = Got (Result Api.Failure Student)
    | Reload
    | MedicalMsg Popover.Msg
    | GuardiansMsg Table.Msg
    | TabsMsg (Tabs.Msg Tab)


init : Context -> Int -> ( Model, Cmd Msg )
init context id =
    ( { id = id
      , student = Remote.Loading
      , medical = Popover.init "student-medical"
      , guardians = Table.init "student-guardians"
      , tabs = Tabs.init "student-tabs" OverviewTab
      }
    , load context id
    )


load : Context -> Int -> Cmd Msg
load context id =
    Ui.get context.settings ("/api/students/" ++ String.fromInt id) Api.People.studentDecoder Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Got result ->
            let
                ( student, effect ) =
                    Ui.settle model.student result
            in
            ( { model | student = student }, Cmd.none, effect )

        Reload ->
            ( { model | student = Remote.refresh model.student }, load context model.id, NoEffect )

        MedicalMsg inner ->
            let
                ( medical, cmd ) =
                    Popover.update inner model.medical
            in
            ( { model | medical = medical }, Cmd.map MedicalMsg cmd, NoEffect )

        GuardiansMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.guardians
            in
            ( { model | guardians = table }, Cmd.map GuardiansMsg cmd, NoEffect )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs
            in
            ( { model | tabs = tabs }, Cmd.map TabsMsg cmd, NoEffect )


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        loaded =
            Remote.toMaybe model.student
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = Copy.student locale
            , subtitle =
                loaded
                    |> Maybe.map (\s -> s.firstName ++ " " ++ s.lastName)
                    |> Maybe.withDefault ""
            , back = Just ( Route.href Route.Students, Copy.students locale )
            , actions =
                if Context.can context "student.write" then
                    [ Button.view
                        [ Button.secondary
                        , Button.icon Icon.edit
                        , Button.href (Link.internal (Route.href (Route.StudentEdit model.id)))
                        , Button.id "student-edit"
                        , Button.settings settings
                        ]
                        (Locale.pick locale { nb = "Rediger", en = "Edit" })
                    ]

                else
                    []
            , badges =
                case loaded of
                    Just s ->
                        [ Badge.status (Ui.statusTone s.status) (Copy.statusName locale s.status)
                        , Badge.view [ Badge.settings settings ] (People.yearShort locale s.yearLevel)
                        ]
                            ++ medicalMarker context model s

                    Nothing ->
                        []
            }
        , if hasDetail loaded then
            Tabs.view TabsMsg
                [ Tabs.ariaLabel (Copy.student locale)
                , Tabs.settings settings
                , Tabs.tabs
                    [ Tabs.tab OverviewTab (People.overview locale) |> Tabs.withPanel (\() -> overviewPanel context model)
                    , Tabs.tab HistoryTab (People.history locale) |> Tabs.withPanel (\() -> historyPanel context model)
                    ]
                ]
                model.tabs

          else
            overviewPanel context model
        ]


hasDetail : Maybe Student -> Bool
hasDetail loaded =
    case Maybe.andThen .detail loaded of
        Just _ ->
            True

        Nothing ->
            False


overviewPanel : Context -> Model -> Html Msg
overviewPanel context model =
    Layout.stack [ Layout.gap 4 ]
        (RemoteView.view
            [ RemoteView.onRetry Reload
            , RemoteView.id "student-overview"
            , RemoteView.settings context.settings
            ]
            model.student
            (overview context model)
        )


{-| The History tab: the audit trail of the student, newest first, with the fields each change touched.
-}
historyPanel : Context -> Model -> Html Msg
historyPanel context model =
    let
        locale =
            Settings.locale context.settings
    in
    AuditLog.view
        [ AuditLog.id "student-history", AuditLog.settings context.settings ]
        { label = People.history locale
        , ids = Ids.int
        , entries = Remote.map (\s -> List.map (entry locale) s.trail) model.student
        }


entry : Locale -> Trail -> AuditLog.Entry Int
entry locale trail =
    let
        base =
            AuditLog.entry { id = trail.id, actor = trail.user, action = trail.summary, at = Time.millisToPosix trail.at }
    in
    if List.isEmpty trail.changes then
        base

    else
        AuditLog.withDiff
            (Diff.fields
                (List.map
                    (\c -> { label = People.fieldName locale c.field, before = nonEmpty c.from, after = nonEmpty c.to })
                    trail.changes
                )
            )
            base


nonEmpty : String -> Maybe String
nonEmpty text =
    if String.isEmpty text then
        Nothing

    else
        Just text


{-| The "Medical note" marker on the name: only when the server sent a note (a teacher of the
student, the registrar and the administrator) and it is not empty.
-}
medicalMarker : Context -> Model -> Student -> List (Html Msg)
medicalMarker context model student =
    case student.detail |> Maybe.andThen .medicalNote of
        Just note ->
            if String.isEmpty note then
                []

            else
                [ Popover.view MedicalMsg
                    [ Popover.icon Icon.info
                    , Popover.title (People.medicalNote (Settings.locale context.settings))
                    , Popover.closeButton
                    , Popover.trigger [ Button.small, Button.secondary ]
                    , Popover.settings context.settings
                    ]
                    model.medical
                    (People.medicalMarker (Settings.locale context.settings))
                    [ Text.paragraph note ]
                ]

        Nothing ->
            []


overview : Context -> Model -> Student -> List (Html Msg)
overview context model student =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    case student.detail of
        Nothing ->
            [ Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (People.limitedNote locale)
            , Card.view [ Card.title (People.overview locale), Card.headingLevel 2 ]
                [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
                    (identityItems settings student)
                ]
            ]

        Just detail ->
            [ Card.view [ Card.title (People.overview locale), Card.headingLevel 2 ]
                [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
                    (identityItems settings student
                        ++ [ DescriptionList.text (People.dateOfBirth locale) (Ui.date settings detail.dateOfBirth)
                           , DescriptionList.text (People.enrolledOn locale) (Ui.date settings detail.enrolledOn)
                           , DescriptionList.maybe (People.leftOn locale) (Maybe.map (Ui.date settings) detail.leftOn)
                           , DescriptionList.text (People.email locale) (dash detail.email)
                           , DescriptionList.text (People.phone locale) (dash detail.phone)
                           , DescriptionList.text (People.postal locale) (address detail)
                           , DescriptionList.text (People.notes locale) (dash detail.notes)
                           ]
                    )
                ]
            , Card.view [ Card.title (Copy.guardians locale), Card.headingLevel 2 ]
                [ Table.view GuardiansMsg
                    [ Table.ariaLabel (Copy.guardians locale)
                    , Table.settings settings
                    , Table.columns (guardianColumns locale)
                    , Table.rowId guardianIds .id
                    , Table.remote (Remote.Loaded detail.guardians)
                    ]
                    model.guardians
                ]
            ]


identityItems : Settings.Settings -> Student -> List (DescriptionList.Item msg)
identityItems settings student =
    let
        locale =
            Settings.locale settings
    in
    [ DescriptionList.text (People.number locale) student.number
    , DescriptionList.text (People.name locale) (student.firstName ++ " " ++ student.lastName)
    , DescriptionList.text (People.yearLabel locale) (String.fromInt student.yearLevel)
    , DescriptionList.text (People.groupLabel locale) (dash student.group)
    ]


dash : String -> String
dash text =
    if String.isEmpty text then
        "–"

    else
        text


address : Api.People.Detail -> String
address detail =
    [ detail.address, String.join " " (List.filter (not << String.isEmpty) [ detail.postalCode, detail.city ]) ]
        |> List.filter (not << String.isEmpty)
        |> String.join ", "
        |> dash


guardianIds : Ids.Ids Int
guardianIds =
    Ids.int


guardianColumns : Locale -> List (Table.Column GuardianRef Msg)
guardianColumns locale =
    [ Table.text (Table.columnId "name") (People.name locale) .name [ Table.minWidth 200 ]
    , Table.text (Table.columnId "relation") (relationLabel locale) (\g -> relationName locale g.relation) [ Table.width 120 ]
    , Table.text (Table.columnId "email") (People.email locale) .email [ Table.minWidth 220 ]
    , Table.text (Table.columnId "phone") (People.phone locale) .phone [ Table.width 140 ]
    , Table.text (Table.columnId "primary") (People.primaryGuardian locale) (\g -> primaryText locale g) [ Table.width 140 ]
    ]


primaryText : Locale -> GuardianRef -> String
primaryText locale g =
    if g.isPrimary then
        People.primaryGuardian locale

    else
        ""


relationLabel : Locale -> String
relationLabel locale =
    Locale.pick locale { nb = "Relasjon", en = "Relation" }


relationName : Locale -> String -> String
relationName locale relation =
    case relation of
        "mother" ->
            Locale.pick locale { nb = "Mor", en = "Mother" }

        "father" ->
            Locale.pick locale { nb = "Far", en = "Father" }

        "guardian" ->
            Copy.guardian locale

        _ ->
            Locale.pick locale { nb = "Annen", en = "Other" }
