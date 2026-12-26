module Page.Issue.Draft exposing (restore, typed)

{-| What is typed on the issue page and not saved, kept while a person whose session ended signs in again:
the comment being written, a posted comment being changed, and the description.
-}

import Json.Decode as D
import Json.Encode as E
import Klar.CommentThread as Thread
import Klar.Ids as Ids
import Klar.MarkdownEditor as MarkdownEditor
import Page.Issue.Types exposing (Model, commentChanged, descriptionChanged, isDirty)


typed : Model -> Maybe E.Value
typed model =
    if isDirty model then
        Just
            (E.object
                (List.filterMap identity
                    [ Just ( "comment", E.string (Thread.draft model.thread) )
                    , Thread.submission Ids.int model.thread
                        |> Maybe.andThen Thread.submissionParent
                        |> Maybe.map (\id -> ( "replyTo", E.int id ))
                    , if descriptionChanged model then
                        Maybe.map (\editor -> ( "description", E.object [ ( "version", E.int model.descVersion ), ( "text", E.string (MarkdownEditor.value editor) ) ] )) model.descEditor

                      else
                        Nothing
                    , if commentChanged model then
                        Maybe.map (\e -> ( "changed", E.object [ ( "id", E.int e.id ), ( "version", E.int e.version ), ( "text", E.string e.text ) ] )) model.editing

                      else
                        Nothing
                    ]
                )
            )

    else
        Nothing


{-| Put it back on a page that opens. The description and the posted comment are still saved from the version
they were opened on, so a change by someone else meanwhile is a conflict and not lost.
-}
restore : Maybe E.Value -> Model -> Model
restore kept model =
    let
        read decoder =
            Maybe.andThen (D.decodeValue decoder >> Result.toMaybe) kept

        withDescription m =
            case read (D.field "description" (D.map2 Tuple.pair (D.field "version" D.int) (D.field "text" D.string))) of
                Just ( version, text ) ->
                    { m | descEditor = Just (MarkdownEditor.init "issue-description-editor" |> MarkdownEditor.setValue text), descVersion = version }

                Nothing ->
                    m

        withChanged m =
            case read (D.field "changed" (D.map3 (\id version text -> { id = id, version = version, text = text, busy = False, problem = Nothing }) (D.field "id" D.int) (D.field "version" D.int) (D.field "text" D.string))) of
                Just editing ->
                    { m | editing = Just editing }

                Nothing ->
                    m
    in
    { model
        | thread =
            model.thread
                |> Thread.setDraft (read (D.field "comment" D.string) |> Maybe.withDefault "")
                |> Thread.setReplyTo Ids.int (read (D.field "replyTo" D.int))
    }
        |> withDescription
        |> withChanged
