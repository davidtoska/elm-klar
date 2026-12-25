module Page.TermCalendarMerge exposing (apply, fields)

{-| The 409 of a calendar event: the fields two people may both have changed, as text to compare, and
the chosen texts put back in the form.
-}

import Api.SchoolCalendar exposing (Event)
import Klar.ConflictResolver as Conflict
import Klar.Date exposing (Date)
import Klar.Form as Form
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)
import Page.TermCalendarSpec as Spec


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


compared : Locale -> List ( String, String, Spec.Values -> String )
compared locale =
    [ ( "title", text locale "Tittel" "Title", .title )
    , ( "kind", text locale "Type" "Kind", .kind >> Spec.kindName locale )
    , ( "period", text locale "Dager" "Days", .period >> periodText locale )
    , ( "noSchool"
      , text locale "Skolefri" "No school"
      , .noSchool
            >> (\on ->
                    if on then
                        text locale "Ja" "Yes"

                    else
                        text locale "Nei" "No"
               )
      )
    , ( "description", text locale "Beskrivelse" "Description", .description >> Maybe.withDefault "" )
    ]


periodText : Locale -> ( Date, Date ) -> String
periodText locale ( from, to ) =
    Format.date locale from ++ " – " ++ Format.date locale to


{-| A chosen text is theirs or the draft's: when it is theirs, their value is put in the form.
-}
apply : Event -> ( String, Maybe String ) -> Form.State () -> Form.State ()
apply theirs ( id, value ) form =
    let
        f =
            Spec.fields

        is get =
            List.member value [ Just (get Locale.en), Just (get Locale.nb) ]
    in
    case id of
        "title" ->
            Form.set f.title (Maybe.withDefault "" value) form

        "description" ->
            Form.set f.description (Maybe.withDefault "" value) form

        "kind" ->
            if is (\l -> Spec.kindName l theirs.kind) then
                Form.set f.kind (Just theirs.kind) form

            else
                form

        "period" ->
            if is (\l -> periodText l ( theirs.from, theirs.to )) then
                Form.set f.period (Just ( theirs.from, theirs.to )) form

            else
                form

        "noSchool" ->
            Form.set f.noSchool (List.member value [ Just "Ja", Just "Yes" ]) form

        _ ->
            form


{-| The fields to choose between; empty while the draft has a problem of its own.
-}
fields : Locale -> Maybe Event -> Form.State () -> Event -> List (Conflict.Field String)
fields locale editing form theirs =
    let
        values state =
            Form.toValues locale Spec.form state |> Result.toMaybe
    in
    case ( editing |> Maybe.andThen (Spec.fill >> values), values form, values (Spec.fill theirs) ) of
        ( Just base, Just yours, Just other ) ->
            List.map (\( id, label, get ) -> Conflict.field id label { base = Just (get base), yours = Just (get yours), theirs = Just (get other) }) (compared locale)

        _ ->
            []
