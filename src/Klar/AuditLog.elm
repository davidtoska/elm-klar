module Klar.AuditLog exposing
    ( view
    , Entry, entry, withDetail, withDiff, withActingAs
    , Attribute, id, search, onLoadMore, onRetry, settings
    )

{-| An immutable activity history with actors, exact times and expandable diffs.

Use when: people need to trace who changed a record and inspect the change.
Do not use when: the events describe a schedule or milestones; use `Klar.Timeline`.

    import Klar.AuditLog as AuditLog
    import Klar.Diff as Diff
    import Klar.Ids as Ids
    import Klar.Remote as Remote
    import Time

    AuditLog.view []
        { label = "Order history"
        , ids = Ids.int
        , entries = Remote.Loaded
            [ AuditLog.entry
                { id = 1, actor = "Ada", action = "Changed delivery address"
                , at = Time.millisToPosix 0
                }
                |> AuditLog.withDiff (Diff.lines [] "Bergen" "Oslo")
            , AuditLog.entry
                { id = 2, actor = "Bo Berg", action = "Cancelled the order"
                , at = Time.millisToPosix 60000
                }
                -- support staff signed in as the customer: "Bo Berg as Ada Lund"
                |> AuditLog.withActingAs "Ada Lund"
            ]
        }

The supplied order is preserved: the application decides chronology and paging.
Search filters only loaded entries and says how many remain. Diffs are built when
data arrives, then revealed with native keyboard-accessible `details`; opening a
diff does not request or mutate data. Unique ids keep an expanded entry attached to
the same event when more entries are added. Exact timestamps use the application's
zone, or explicitly UTC until one is supplied. All `Remote` states are handled.

Paging is yours: `onLoadMore` sends one message and the application appends the next page,
asked for with the server's cursor, to the rows it holds (the log keeps an open diff by
entry id). The button goes away with the last page, and the keyboard focus with it: see
`onLoadMore`. Recipe 25 in `website/RECIPES.md` shows the model, the update and the traps.

@docs view


# Entries

@docs Entry, entry, withDetail, withDiff, withActingAs


# Attributes

@docs Attribute, id, search, onLoadMore, onRetry, settings

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Keyed as Keyed
import Klar.Diff as Diff exposing (Diff)
import Klar.Format as Format
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Collection as Collection
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote exposing (Remote)
import Klar.Search as Search
import Klar.Settings as Settings exposing (Settings)
import Klar.TextInput as TextInput
import Time


{-| An event with an application id, actor, action and exact instant.
-}
type Entry id
    = Entry { id : id, actor : String, actingAs : Maybe String, action : String, at : Time.Posix, detail : String, diff : Maybe Diff }


{-| Creates an event without a description or diff. Actor and action are your text.
-}
entry : { id : id, actor : String, action : String, at : Time.Posix } -> Entry id
entry data =
    Entry { id = data.id, actor = data.actor, actingAs = Nothing, action = data.action, at = data.at, detail = "", diff = Nothing }


{-| The person the actor acted as: impersonation ("Bo Berg" signed in as the customer "Ada
Lund") or delegation (an assistant acting with a manager's rights; the word is always "as",
there is no "for"). The `actor` stays the one who
really did it; the entry reads "Bo Berg as Ada Lund · Cancelled the order" ("som" in
Norwegian), in the text and in what screen readers read, and search finds both names.
A blank name, or the actor's own name, is ignored; a later call replaces an earlier one.
Nobody by default.

    AuditLog.entry { id = 2, actor = "Bo Berg", action = "Cancelled the order", at = at }
        |> AuditLog.withActingAs "Ada Lund"

-}
withActingAs : String -> Entry id -> Entry id
withActingAs person (Entry data) =
    Entry
        { data
            | actingAs =
                Internal.nonEmpty person
                    |> Maybe.map String.trim
                    |> Maybe.andThen
                        (\name ->
                            if name == String.trim data.actor then
                                Nothing

                            else
                                Just name
                        )
        }


{-| Adds a plain-text description, also included in search. Replaces an earlier detail.
-}
withDetail : String -> Entry id -> Entry id
withDetail detail (Entry data) =
    Entry { data | detail = detail }


{-| Attaches a precomputed diff, collapsed initially. Replaces an earlier diff.
-}
withDiff : Diff -> Entry id -> Entry id
withDiff diff (Entry data) =
    Entry { data | diff = Just diff }


{-| Optional history behaviour. Later attributes win.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


type alias Config msg =
    { id : Maybe String
    , search : Maybe ( String, String -> msg )
    , onLoadMore : Maybe msg
    , onRetry : Maybe msg
    , locale : Locale
    , settings : Settings
    }


{-| A DOM id unique on the page. It is on the log in every state (loading, failed, empty,
the events), and the log can always take focus, so `Klar.focus` with it is the way back
when a button that had the focus goes away: "Try again", and "Load more" with the last page
(see `onLoadMore`). It also
names the search input, so use it when two histories appear on the same page.
Absent by default; then the search field derives its id from its label.
-}
id : String -> Attribute msg
id value =
    Attribute (\c -> { c | id = Just value })


{-| Adds a controlled search of actor (and the person acted as), action and detail in loaded entries.
Search ignores case and accents. No search field by default.
-}
search : String -> (String -> msg) -> Attribute msg
search query toMsg =
    Attribute (\c -> { c | search = Just ( query, toMsg ) })


{-| Adds a load-more button; it also appears when search has no matches. Leave it out once
the last page has come. The button is then gone, and the focus with it, so give the log an
`id` and move the focus there in the same `update`:

    GotPage (Ok page) ->
        ( { model
            | events = Remote.settle model.events (Ok (Remote.withDefault [] model.events ++ page.rows))
            , next = page.next
          }
        , if model.onButton && page.next == Nothing then
            Klar.focus "order-history" NoOp

          else
            Cmd.none
        )

`onButton` is yours: true while a button of the log has the focus. `Klar.focus` does not ask
where the focus is, so without it somebody who has gone on to type in a field while the page
loads would lose their place. Recipe 25 in `website/RECIPES.md` keeps it with `focusin` and
`focusout` around the log, and shows the request, "Try again" and late answers.

-}
onLoadMore : msg -> Attribute msg
onLoadMore msg =
    Attribute (\c -> { c | onLoadMore = Just msg })


{-| Retry for initial failures and failed refreshes. Absent by default.
-}
onRetry : msg -> Attribute msg
onRetry msg =
    Attribute (\c -> { c | onRetry = Just msg })


{-| The language of the built-in text (`Settings.withLocale`; English without it), the
time zone and the timestamp formatting. Defaults to `Settings.default`, explicitly UTC.
-}
settings : Settings -> Attribute msg
settings value =
    Attribute (\c -> { c | settings = value, locale = Settings.locale value })


{-| A named history of uniquely identified entries. Neither events nor their
order are changed by the component.
-}
view : List (Attribute msg) -> { label : String, ids : Ids id, entries : Remote (List (Entry id)) } -> Html msg
view attributes data =
    let
        c =
            List.foldl (\(Attribute change) acc -> change acc)
                { id = Nothing, search = Nothing, onLoadMore = Nothing, onRetry = Nothing, locale = Locale.default, settings = Settings.default }
                attributes

        pick en nb =
            Locale.pick c.locale { en = en, nb = nb }

        render entries =
            let
                query =
                    Maybe.map Tuple.first c.search |> Maybe.withDefault ""

                visible =
                    -- the text as people read it ("Bo Berg as Ada Lund"), so the sentence is found too
                    List.filter (\(Entry e) -> Search.matches query (e.actor ++ (Maybe.map (\person -> pick " as " " som " ++ person) e.actingAs |> Maybe.withDefault "") ++ " " ++ e.action ++ " " ++ e.detail)) entries

                -- "Bo Berg" or "Bo Berg as Ada Lund": both names stand out, the word between is text
                who e =
                    Html.strong [] [ Html.text e.actor ]
                        :: (case e.actingAs of
                                Just person ->
                                    [ Html.text (pick " as " " som ")
                                    , Html.strong [] [ Html.text person ]
                                    ]

                                Nothing ->
                                    []
                           )

                row (Entry e) =
                    ( Ids.toKey data.ids e.id
                    , Html.li [ Internal.cls [ "klar-audit-log__entry" ] ]
                        [ Html.div [ Internal.cls [ "klar-audit-log__rail" ], Attr.attribute "aria-hidden" "true" ] []
                        , Html.div [ Internal.cls [ "klar-audit-log__body" ] ]
                            [ Html.div [ Internal.cls [ "klar-audit-log__head" ] ]
                                [ Html.span [] (who e ++ [ Html.text (" · " ++ e.action) ])
                                , Html.span [ Internal.cls [ "klar-workbench__meta" ] ] [ Html.text (Settings.dateTime (Settings.withLocale c.locale c.settings) e.at) ]
                                ]
                            , if e.detail == "" then
                                Html.text ""

                              else
                                Html.p [ Internal.cls [ "klar-workbench__prose" ] ] [ Html.text e.detail ]
                            , case e.diff of
                                Just diff ->
                                    Html.details [ Internal.cls [ "klar-audit-log__diff" ] ]
                                        [ Html.summary [] [ Html.text (pick "Inspect changes" "Undersøk endringer") ]
                                        , Diff.viewStatic [ Diff.settings (Settings.withLocale c.locale c.settings), Diff.ariaLabel (pick "Changes: " "Endringer: " ++ e.action) ] diff
                                        ]

                                Nothing ->
                                    Html.text ""
                            ]
                        ]
                    )
            in
            Html.div []
                [ Html.div [ Internal.cls [ "klar-workbench__bar" ] ]
                    [ case c.search of
                        Just ( value, toMsg ) ->
                            TextInput.view ([ TextInput.label (pick "Search loaded history" "Søk i innlastet historikk"), TextInput.value value, TextInput.onInput toMsg, TextInput.search, TextInput.settings c.settings ] ++ (Maybe.map (\domId -> [ TextInput.id (domId ++ "-search") ]) c.id |> Maybe.withDefault []))

                        Nothing ->
                            Html.text ""
                    , Html.span [ Attr.attribute "role" "status" ] [ Html.text (Format.int c.locale (List.length visible) ++ pick " of " " av " ++ Format.int c.locale (List.length entries) ++ " " ++ Format.plural c.locale (List.length entries) { one = pick "loaded event" "innlastet hendelse", other = pick "loaded events" "innlastede hendelser" }) ]
                    ]
                , if List.isEmpty visible then
                    Collection.empty (pick "No matching events" "Ingen samsvarende hendelser")

                  else
                    Keyed.ol [ Internal.cls [ "klar-audit-log__list" ] ] (List.map row visible)
                , Collection.more c.locale c.onLoadMore
                ]
    in
    Html.section [ Internal.cls [ "klar-audit-log" ], Attr.attribute "aria-label" data.label, Attr.tabindex -1, Internal.idMaybe c.id ]
        (Collection.view { locale = c.locale, settings = c.settings, onRetry = c.onRetry, onLoadMore = c.onLoadMore } (pick "No activity yet" "Ingen aktivitet ennå") data.entries render)
