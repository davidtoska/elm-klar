module Page.PrintReportCard exposing (Model, Msg(..), init, update, view)

{-| Screen 25, the printed report card (COMMON 1.19): school name, student, term, the course table,
absence in days and lessons (undocumented and documented), the comment, the issue date, the
signatory and the signature lines. No shell; the labels follow the language of the settings. The
Print button asks Main for the `printPage` port.
-}

import Api
import Api.ReportCards as Data exposing (Card)
import Context exposing (Context)
import Html exposing (Html)
import Html.Attributes as Attributes
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Text as Text
import Ui exposing (Effect)


type alias Model =
    { card : Remote Card }


type Msg
    = Got (Result Api.Failure Card)
    | PrintClicked


init : Context -> Int -> ( Model, Cmd Msg )
init context id =
    ( { card = Remote.Loading }
    , Ui.get context.settings
        ((if Context.can context "portal.read" then
            "/api/portal/report-cards/"

          else
            "/api/report-cards/"
         )
            ++ String.fromInt id
        )
        Data.cardDecoder
        Got
    )


update : Msg -> Model -> ( Model, Effect )
update msg model =
    case msg of
        Got result ->
            let
                ( card, effect ) =
                    Ui.settle model.card result
            in
            ( { model | card = card }, effect )

        PrintClicked ->
            ( model, Ui.NoEffect )


percentText : Maybe Int -> String
percentText bp =
    case bp of
        Just v ->
            String.fromFloat (toFloat (round (toFloat v / 10)) / 10) ++ " %"

        Nothing ->
            "-"


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            Locale.pick locale { nb = nb, en = en }
    in
    case Remote.toMaybe model.card of
        Nothing ->
            Html.div [ Attributes.id "print-loading" ] [ Text.secondary (tx "Laster vitnemål ..." "Loading the report card ...") ]

        Just c ->
            Html.main_ [ Attributes.id "print-card", Attributes.style "max-width" "190mm", Attributes.style "margin" "0 auto", Attributes.style "padding" "8mm" ]
                [ Html.div [ Attributes.class "print-hide" ]
                    [ Button.view [ Button.id "print-button", Button.primary, Button.onClick PrintClicked, Button.settings settings ] (tx "Skriv ut" "Print") ]
                , Html.h1 [] [ Html.text (c.school ++ ": " ++ tx "Vitnemål" "Report card") ]
                , DescriptionList.view [ DescriptionList.settings settings, DescriptionList.columns 2 ]
                    [ DescriptionList.text (tx "Elev" "Student") c.studentName
                    , DescriptionList.text (tx "Elevnummer" "Student number") c.number
                    , DescriptionList.text (tx "Klasse" "Group") c.group
                    , DescriptionList.text (tx "Termin" "Term") c.term
                    ]
                , Html.table [ Attributes.id "print-lines", Attributes.style "width" "100%", Attributes.style "border-collapse" "collapse", Attributes.attribute "aria-label" (tx "Fag og karakterer" "Courses and marks") ]
                    [ Html.thead []
                        [ Html.tr []
                            (List.map (\h -> Html.th [ Attributes.style "text-align" "left", Attributes.style "border-bottom" "1px solid #000" ] [ Html.text h ])
                                [ tx "Fag" "Course", tx "Lærer" "Teacher", tx "Prosent" "Percent", tx "Karakter" "Mark", tx "Poeng" "Credits", tx "Kommentar" "Comment" ]
                            )
                        ]
                    , Html.tbody []
                        (List.map
                            (\l ->
                                Html.tr [ Attributes.class "print-row" ]
                                    (List.map (\v -> Html.td [ Attributes.style "padding" "2px 4px" ] [ Html.text v ])
                                        [ l.courseTitle, l.teacherName, percentText l.percentBp, l.mark, String.fromInt l.credits, l.comment ]
                                    )
                            )
                            c.lines
                        )
                    ]
                , Html.h2 [] [ Html.text (tx "Fravær" "Absence") ]
                , DescriptionList.view [ DescriptionList.settings settings, DescriptionList.columns 2 ]
                    [ DescriptionList.text (tx "Hele dager" "Whole days") (String.fromInt c.days)
                    , DescriptionList.text (tx "Timer i alt" "Lessons held") (String.fromInt c.lessons)
                    , DescriptionList.text (tx "Timer uten gyldig grunn" "Lessons undocumented") (String.fromInt c.absentLessons)
                    , DescriptionList.text (tx "Timer med gyldig fravær" "Lessons documented") (String.fromInt c.excusedLessons)
                    ]
                , Html.h2 [] [ Html.text (tx "Kommentar fra kontaktlæreren" "Homeroom teacher's comment") ]
                , Html.p [] [ Html.text c.homeroomComment ]
                , Html.p [] [ Html.text (tx "Utstedt " "Issued " ++ dateText settings c.issuedOn ++ ", " ++ c.signatory) ]
                , Html.div [ Attributes.class "print-row", Attributes.style "display" "flex", Attributes.style "gap" "20mm", Attributes.style "margin-top" "20mm" ]
                    [ signature (tx "Rektor" "Principal")
                    , signature (tx "Kontaktlærer" "Homeroom teacher")
                    ]
                ]


dateText : Settings.Settings -> String -> String
dateText =
    Ui.date


signature : String -> Html msg
signature label =
    Html.div [ Attributes.style "flex" "1", Attributes.style "border-top" "1px solid #000", Attributes.style "padding-top" "2mm" ] [ Html.text label ]
