module Page.EventEdit.Merge exposing (apply, fields)

{-| Two versions of one event side by side after a 409: the fields the resolver shows, and the
chosen values written back into the form.
-}

import Api.EventEdit exposing (Editor)
import Copy.Calendar as Copy
import Klar.ConflictResolver as ConflictResolver
import Klar.Date as Date
import Klar.Form as Form
import Klar.Locale exposing (Locale)
import Page.EventEdit.Fields as Fields
import Page.EventEdit.Wall exposing (FieldId(..), dateOf, endOf, orTime, startOf, timeOf, wallOf)


apply : ( FieldId, Maybe String ) -> Form.State () -> Form.State ()
apply ( id, value ) state =
    let
        text =
            Maybe.withDefault "" value
    in
    case id of
        TitleField ->
            Form.set Fields.fields.title text state

        StartField ->
            state |> Form.set Fields.fields.startDate (dateOf text) |> Form.set Fields.fields.startTime (orTime (timeOf text) (Form.get Fields.fields.startTime state))

        EndField ->
            state |> Form.set Fields.fields.endDate (dateOf text) |> Form.set Fields.fields.endTime (orTime (timeOf text) (Form.get Fields.fields.endTime state))

        ZoneField ->
            Form.set Fields.fields.zone (Just text) state

        LocationField ->
            Form.set Fields.fields.location text state

        DescriptionField ->
            Form.set Fields.fields.description text state


fields : Locale -> Maybe Editor -> Form.State () -> Editor -> List (ConflictResolver.Field FieldId)
fields l base state theirs =
    let
        wall date time =
            if Form.get Fields.fields.allDay state then
                Maybe.map Date.toIso (Form.get date state)

            else
                Maybe.map2 wallOf (Form.get date state) (Form.get time state)

        one id label get yours =
            ConflictResolver.field id label { base = Maybe.map get base, yours = yours, theirs = Just (get theirs) }
    in
    [ one TitleField (Copy.title l) .title (Just (Form.get Fields.fields.title state))
    , one StartField (Copy.starts l) startOf (wall Fields.fields.startDate Fields.fields.startTime)
    , one EndField (Copy.ends l) endOf (wall Fields.fields.endDate Fields.fields.endTime)
    , one ZoneField (Copy.zone l) .zone (Form.get Fields.fields.zone state)
    , one LocationField (Copy.location l) .location (Just (Form.get Fields.fields.location state))
    , one DescriptionField (Copy.description l) .description (Just (Form.get Fields.fields.description state))
    ]
