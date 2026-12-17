module Klar.ServerList.Helpers exposing (..)

{-| Small pure helpers over the internal state of a `Klar.ServerList`. Not exposed.
-}

import Klar.FilterBar as FilterBar
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.ServerList.Address exposing (ownParams, sameRule)
import Klar.ServerList.Types exposing (..)
import Klar.Table as Table


askedOf : Inner id row -> Asked
askedOf inner =
    { query = Table.query inner.table, rule = FilterBar.rule inner.filterBar, params = inner.params }


{-| Whether the list still shows what the last step of `fromQueryString` asked for.
-}
addressAlreadyAsked : Inner id row -> Bool
addressAlreadyAsked inner =
    case inner.addressAsked of
        Just asked ->
            let
                now =
                    askedOf inner
            in
            (asked.query == now.query)
                && sameRule asked.rule now.rule
                && (asked.params == now.params)

        Nothing ->
            False


{-| The rows in a block of a list that scrolls.
-}
blockSize : Int
blockSize =
    100


pendingName : Pending -> Maybe String
pendingName pending =
    case pending of
        NoPending ->
            Nothing

        Apply name ->
            Just name

        Mark name ->
            name


hasData : Remote a -> Bool
hasData remote =
    case Remote.toMaybe remote of
        Just _ ->
            True

        Nothing ->
            False


{-| The user applied a view (or "Reset", or a link named one): its rule goes into the
filter bar, and the query and the layout it holds into the table. A view without a
query, and "Reset" to no view, take away the search and the column filters; the sort
and the page size stay. A view without a layout leaves the columns as they are.
-}
loadActiveView : Inner id row -> Inner id row
loadActiveView inner =
    let
        active =
            SavedViews.active inner.views

        newRule =
            active |> Maybe.map .rule |> Maybe.withDefault Rule.emptyGroup
    in
    { inner
        | filterBar = FilterBar.setRule newRule inner.filterBar
        , params = activeViewParams inner
        , table =
            (case active |> Maybe.andThen .query of
                Just q ->
                    Table.setQuery q inner.table

                Nothing ->
                    Table.clearFilters inner.table
            )
                |> (case active |> Maybe.andThen .layout of
                        Just layout ->
                            Table.setLayout layout

                        Nothing ->
                            identity
                   )
    }


{-| The parameters with the active view applied: a view saved with the page's parameters
sets those a view keeps; one without leaves them, and the other parameters (the scope of
the page) always stay.
-}
activeViewParams : Inner id row -> List ( String, String )
activeViewParams inner =
    case SavedViews.active inner.views |> Maybe.andThen .params of
        Just pairs ->
            ownParams inner.paramNames
                (List.filter (\( name, _ ) -> not (List.member name inner.viewParamNames)) inner.params
                    ++ viewParams inner pairs
                )

        Nothing ->
            inner.params


{-| On the state of `init` (before `update` ran), the default view that `init` applied
before the names were known (`setParamNames`, `setViewParamNames`) sets its parameters now,
unless a parameter a view keeps is already set (a default view never replaces one).
-}
reapplyDefaultParams : Inner id row -> Inner id row
reapplyDefaultParams inner =
    let
        activeName =
            SavedViews.active inner.views |> Maybe.map .name

        defaultName =
            SavedViews.defaultView inner.views |> Maybe.map .name
    in
    if
        inner.fresh
            && (activeName /= Nothing)
            && (activeName == defaultName)
            && List.isEmpty (viewParams inner inner.params)
    then
        { inner | params = activeViewParams inner }

    else
        inner


{-| The pairs of `pairs` whose name a saved view keeps (`setViewParamNames`).
-}
viewParams : Inner id row -> List ( String, String ) -> List ( String, String )
viewParams inner pairs =
    List.filter (\( name, _ ) -> List.member name inner.viewParamNames) pairs


{-| The parameters the saved views get as `currentParams`: those views keep, plus the
pairs of the active view with a name the list does not keep (not in `setViewParamNames`,
or not declared). Applying ignores those, so the view must not read "modified" for them;
a view saved from it carries them along, ignored as before.
-}
heldParams : Inner id row -> List ( String, String )
heldParams inner =
    let
        kept name =
            List.member name inner.viewParamNames && List.member name inner.paramNames

        ignored =
            SavedViews.active inner.views
                |> Maybe.andThen .params
                |> Maybe.withDefault []
                |> List.filter (\( name, _ ) -> not (kept name))
    in
    viewParams inner inner.params ++ ignored


{-| Whether the user has filtered or paged the list yet: a default view that arrives
later must not replace what they did. The sort and the page size do not count: the
application may set them from a stored setting before the views come. A parameter that
saved views keep (`setViewParamNames`) counts: a default view would replace it.
-}
untouched : Inner id row -> Bool
untouched inner =
    let
        q =
            Table.query inner.table
    in
    Rule.isEmpty (FilterBar.rule inner.filterBar)
        && (q.search == "")
        && List.isEmpty q.filters
        && (q.page == 1)
        && (SavedViews.active inner.views == Nothing)
        && List.isEmpty (viewParams inner inner.params)


{-| How long the live region waits before it says how many rows wait, so a fast tail
is announced every few seconds, not on every arrival.
-}
announceDelay : Float
announceDelay =
    3000
