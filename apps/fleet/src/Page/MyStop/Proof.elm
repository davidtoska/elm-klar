module Page.MyStop.Proof exposing (Config, card, question)

{-| The proof of a stop: the files on it with the queue that adds more, and the question before a recording
that would leave a chosen file behind.
-}

import Api.Orders as Orders
import Context exposing (Context)
import Copy.Driver as Words
import Copy.Failure as Failure
import File exposing (File)
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Ids as Ids
import Klar.ListItem as ListItem
import Klar.Overlay as Overlay
import Klar.Theme as Theme
import Klar.UploadQueue as UploadQueue
import Page.MyStop.Uploads as Uploads


type alias Config msg =
    { toMsg : UploadQueue.Msg -> msg
    , onAdd : List File -> msg
    , onStart : Int -> msg
    , onCancel : Int -> msg
    , onRemove : Int -> msg
    , onDelete : Int -> msg
    }


card : Context -> Config msg -> { files : List Orders.File, uploads : List Uploads.Entry, queue : UploadQueue.State } -> Html msg
card ctx config proof =
    let
        files =
            if List.isEmpty proof.files then
                []

            else
                [ ListItem.list [ ListItem.ariaLabel (Words.word ctx.locale "added"), ListItem.settings ctx.settings ] (List.map (fileRow ctx config) proof.files) ]
    in
    Card.view [ Card.title (Words.uploadLabel ctx.locale), Card.headingLevel 2, Card.id "stop-proof" ]
        (files
            ++ [ UploadQueue.view config.toMsg
                    [ UploadQueue.accept [ ".jpg", ".jpeg", ".png", ".pdf" ]
                    , UploadQueue.maxSize 5242880
                    , UploadQueue.maxFiles 4
                    , UploadQueue.addImmediately
                    , UploadQueue.onStart config.onStart
                    , UploadQueue.onRetry config.onStart
                    , UploadQueue.onCancel config.onCancel
                    , UploadQueue.onRemove config.onRemove
                    , UploadQueue.settings ctx.settings
                    ]
                    { label = Words.uploadLabel ctx.locale, ids = Ids.int, uploads = List.map Uploads.toUpload proof.uploads, onAdd = config.onAdd }
                    proof.queue
               ]
        )


fileRow : Context -> Config msg -> Orders.File -> Html msg
fileRow ctx config file =
    ListItem.view
        [ ListItem.secondary (Words.word ctx.locale "added")
        , ListItem.trailing
            [ Button.view
                [ Button.ghost, Button.small, Button.id ("remove-file-" ++ String.fromInt file.id), Button.onClick (config.onDelete file.id), Button.settings ctx.settings ]
                (Words.word ctx.locale "remove")
            ]
        ]
        file.filename


{-| Names the files that are not stored, and says what happens next: the recording waits for those on their
way, a failed one needs another try.
-}
question : Context -> { toMsg : ConfirmDialog.Msg -> msg, onRecord : msg } -> List Uploads.Unstored -> ConfirmDialog.State -> Overlay.Overlay msg
question ctx config files state =
    let
        line file =
            file.name ++ ": " ++ (Maybe.map (Failure.text ctx.locale) file.why |> Maybe.withDefault (Words.word ctx.locale "filesSending"))
    in
    ConfirmDialog.view config.toMsg
        [ ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.message
            (Words.word ctx.locale
                (if List.all (\f -> f.why == Nothing) files then
                    "filesWait"

                 else
                    "filesFailed"
                )
            )
        , ConfirmDialog.consequences (List.map line files)
        , ConfirmDialog.confirmLabel (Words.word ctx.locale "filesWithout")
        , ConfirmDialog.cancelLabel (Words.word ctx.locale "filesBack")
        , ConfirmDialog.onConfirm config.onRecord
        , ConfirmDialog.settings ctx.settings
        ]
        state
        (Words.filesNotStored ctx.locale (List.length files))
