module Klar.Switch exposing
    ( view, Attribute
    , checked, onCheck, loading
    , label, hint, error, errorMaybe, ariaLabel
    , size, controlAtEnd, disabled, readOnly, id, settings
    )

{-| An on/off switch for a setting that takes effect at once ("Email
notifications"). Use a [Klar.Checkbox](Klar-Checkbox) instead when the choice is
part of a form that is saved with a button.

Use when: an on/off setting that takes effect at once, such as email notifications.
Do not use when: the choice is part of a form that is saved with a button (`Klar.Checkbox`).

    import Klar.Switch as Switch

    Switch.view
        [ Switch.label "Email notifications"
        , Switch.hint "You get an email when an order ships."
        , Switch.checked model.notify
        , Switch.onCheck NotifyChecked
        , Switch.loading model.saving
        , Switch.errorMaybe model.notifyError
        ]

The application owns the value: `checked` says whether the switch is on, and
`onCheck` gets the new value when the user clicks the switch or its label, or
presses Space on it. A setting that is saved at once stores the new value, marks
the model as saving until the answer arrives, and sends the request; when the
save fails it puts the old value back and says why:

    NotifyChecked value ->
        if value == model.notify then
            -- pressed again while the last change is being saved
            ( model, Cmd.none )

        else
            ( { model | notify = value, saving = True, notifyError = Nothing }, saveNotify value )

    NotifySaved (Ok ()) ->
        ( { model | saving = False }, Cmd.none )

    NotifySaved (Err _) ->
        ( { model | notify = not model.notify, saving = False, notifyError = Just "Could not save. Try again." }
        , Cmd.none
        )

It is a checkbox with `role="switch"`, so screen readers say "on" and "off".
While `loading` is `True` (the application is saving the new value) the knob
shows a spinner, screen readers hear "Saving ...", and neither a click nor Space
changes the switch: it keeps showing the value the application gives it, and it
keeps the keyboard focus.

The hint and the error message are drawn under the label, or beside the switch
when there is no label (a switch without a label needs `ariaLabel`). Both are
joined to the switch with `aria-describedby`, so a screen reader reads the error with
the switch (it is not announced on its own). A switch draws these parts itself and does not use
[Klar.Field](Klar-Field); it has the same `hint`, `error` and `errorMaybe` as the
fields, and `ariaLabel` instead of `labelHidden`.


# View

@docs view, Attribute


# Value

@docs checked, onCheck, loading


# Label and messages

@docs label, hint, error, errorMaybe, ariaLabel


# Look and behavior

@docs size, controlAtEnd, disabled, readOnly, id, settings

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Json.Decode as Decode
import Klar.Field.Config as FieldConfig
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Locale as Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme exposing (Size(..))


{-| A setting of a switch. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


type alias Config msg =
    { label : Maybe String
    , labelContext : String
    , hint : Maybe String
    , error : Maybe String
    , checked : Bool
    , disabled : Bool
    , readOnly : Bool
    , loading : Bool
    , onCheck : Maybe (Bool -> msg)
    , id : Maybe String
    , ariaLabel : Maybe String
    , size : Size
    , controlAtEnd : Bool
    , locale : Locale
    }


configure : List (Attribute msg) -> Config msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { label = Nothing
        , labelContext = ""
        , hint = Nothing
        , error = Nothing
        , checked = False
        , disabled = False
        , readOnly = False
        , loading = False
        , onCheck = Nothing
        , id = Nothing
        , ariaLabel = Nothing
        , size = Medium
        , controlAtEnd = False
        , locale = Locale.default
        }
        attributes


{-| The text next to the switch. A click on it toggles the switch, and it is the
accessible name of the switch. Without a label the switch is bare: give it an
`ariaLabel`.
-}
label : String -> Attribute msg
label text =
    let
        read =
            FieldConfig.readLabel text
    in
    Attribute (\config -> { config | label = Just read.label, labelContext = read.context })


{-| A line of gray explanation under the label (beside the switch when there is
no label), joined to the switch with `aria-describedby`. An empty text counts as
none.
-}
hint : String -> Attribute msg
hint text =
    Attribute (\config -> { config | hint = Just text })


{-| Marks the switch invalid (a red outline and `aria-invalid`) and shows the
message in red under the label (beside the switch when there is no label). The
message is joined to the switch with `aria-describedby`, and screen readers read
it with the switch; it is not announced on its own. An empty text counts as no error, so there is never a red
outline without a message.
-}
error : String -> Attribute msg
error text =
    Attribute (\config -> { config | error = Just text })


{-| Like `error`, for a message that may not be there: `Nothing` shows no
error, such as the reason the last save failed.

    Switch.errorMaybe model.notifyError

-}
errorMaybe : Maybe String -> Attribute msg
errorMaybe maybe =
    Attribute (\config -> { config | error = maybe })


{-| Whether the switch is on. The default is `False`. The switch always shows
the value it is given, also while it is `loading`.
-}
checked : Bool -> Attribute msg
checked value =
    Attribute (\config -> { config | checked = value })


{-| Dims the switch and makes it unchangeable and unfocusable (the HTML
`disabled` attribute). The default is `False`.
-}
disabled : Bool -> Attribute msg
disabled value =
    Attribute (\config -> { config | disabled = value })


{-| Shows the setting without letting the user change it, for a user who may not
change it. Unlike `disabled` it is not dimmed, and Tab still reaches it, so a
screen reader can read it ("Email notifications, switch, on, read only"); a click
or Space changes nothing. With `onCheck` the switch stays the same native input
with `aria-readonly`, so it keeps the focus when `readOnly` turns on or off (a
setting the server locks after a save): the click is cancelled and `onCheck` gets
the value the switch already has, as while `loading`. Without `onCheck` the track
is drawn as a button with `role="switch"`, `aria-checked` and `aria-readonly`,
with the same `id`; give a switch whose `readOnly` changes while it may have the
focus an `onCheck`. `disabled` wins over it. The default is `False`.

Give the reason it cannot be changed with `hint`: it is shown with the label and
read with the switch (`aria-describedby`). There is no separate "locked"
attribute.

    Switch.view
        [ Switch.id "product-active"
        , Switch.label "Active"
        , Switch.checked product.active
        , Switch.readOnly True
        , Switch.hint "Products with open orders stay active."
        , Switch.onCheck ActiveChecked
        ]

In a `Klar.Form`, put both in the control's attributes
(`Form.switch v fields.active [ Switch.readOnly True, Switch.hint reason ]`); a
hint declared with `Spec.hint` wins over yours, so leave it undeclared there.

-}
readOnly : Bool -> Attribute msg
readOnly value =
    Attribute (\config -> { config | readOnly = value })


{-| While `True` the application is saving the change: the knob shows a
spinner, the switch announces `aria-busy`, a screen-reader-only "Saving ..." is
read out, and the switch is `aria-disabled`: a click or Space changes nothing.
The switch keeps the keyboard focus, so a keyboard user can go on from it. A
click or Space while saving sends the value the switch already has to `onCheck`,
so compare it with your model before you save again (see the module example).
Pass a field of your model. The default is `False`.
-}
loading : Bool -> Attribute msg
loading value =
    Attribute (\config -> { config | loading = value })


{-| The message sent when the user toggles the switch. It gets the new value,
`True` for on. Store it, or wait for the server to confirm it, and give it back
with `checked`.

    Switch.onCheck NotifyChecked

While the switch is `loading` or `readOnly` a click or Space is cancelled and
this gets the value the switch already has. An update that saves on every change
compares first, so that it does not send the same save twice:

    NotifyChecked value ->
        if value == model.notify then
            ( model, Cmd.none )

        else
            ( { model | notify = value, saving = True }, saveNotify value )

A switch without `onCheck` still flips when it is clicked, and then shows
something the model does not say: give it `onCheck` or `readOnly`.

-}
onCheck : (Bool -> msg) -> Attribute msg
onCheck toMsg =
    Attribute (\config -> { config | onCheck = Just toMsg })


{-| The DOM id of the switch, for moving focus to it with `Klar.focus`. No id is
set by default. The label, the hint and the error message get the ids
`<id>-label`, `<id>-description` and `<id>-error`. Without an id the label has
no id (it names the switch as an `aria-label`), and the hint and the error get an
id made from the label, hint and error texts together, so two switches only share
an id when all their texts are equal: give those (the rows of a table) an id each.
-}
id : String -> Attribute msg
id value =
    Attribute (\config -> { config | id = Just value })


{-| The accessible name when there is no visible label, such as "Active" in the
row of a table. It becomes the `aria-label` of the switch.
-}
ariaLabel : String -> Attribute msg
ariaLabel value =
    Attribute (\config -> { config | ariaLabel = Just value })


{-| The size of the switch and its text: `Small`, `Medium` or `Large` (see
[Klar.Theme](Klar-Theme)). The default is `Medium`.
-}
size : Size -> Attribute msg
size value =
    Attribute (\config -> { config | size = value })


{-| Puts the switch at the far end of the row with the label first, like a
list of settings. The row fills the width of its container, so put the switch in
something wider than itself, such as a card or a stack.
-}
controlAtEnd : Attribute msg
controlAtEnd =
    Attribute (\config -> { config | controlAtEnd = True })


{-| The settings of the application (`Klar.Settings`), which give the language of the built-in text, which is the "Saving ..." that screen
readers hear while the switch is `loading`. English by default.
-}
settings : Settings -> Attribute msg
settings given =
    Attribute (\config -> { config | locale = Settings.locale given })


{-| A switch with its label, hint and error message, or bare. See the module
documentation for the attributes that matter most: `checked`, `onCheck` and
`loading`.
-}
view : List (Attribute msg) -> Html msg
view attributes =
    let
        config =
            configure attributes

        -- The ids of the parts: from the id of the switch. Without one the label
        -- needs no id (the name is an aria-label), and the hint and the error get
        -- an id made from all three texts, so two switches only share one when
        -- they say the same thing.
        partId =
            case config.id of
                Just given ->
                    given

                Nothing ->
                    "klar-switch-"
                        ++ Internal.sanitizeId
                            (String.toLower
                                (String.join "-"
                                    [ Maybe.withDefault (Maybe.withDefault "switch" config.ariaLabel) config.label
                                    , Maybe.withDefault "" config.hint
                                    , Maybe.withDefault "" config.error
                                    ]
                                )
                            )

        labelId =
            partId ++ "-label"

        descriptionId =
            partId ++ "-description"

        errorId =
            partId ++ "-error"

        -- A blank text is no text: there is nothing to show or to refer to.
        shownHint =
            Maybe.andThen Internal.nonEmpty config.hint

        shownError =
            Maybe.andThen Internal.nonEmpty config.error

        -- aria-describedby only names elements that are drawn below.
        described =
            List.filterMap identity
                [ Maybe.map (\_ -> descriptionId) shownHint
                , Maybe.map (\_ -> errorId) shownError
                ]

        labelIdAttr =
            case config.id of
                Just _ ->
                    [ Attr.id labelId ]

                Nothing ->
                    []

        hasText =
            config.label /= Nothing || shownHint /= Nothing || shownError /= Nothing

        isReadOnly =
            config.readOnly && not config.disabled

        isLoading =
            config.loading && not config.disabled && not isReadOnly

        -- Read only with onCheck: the same native input as always, whose click is
        -- cancelled like while loading, so it keeps the focus when readOnly turns
        -- on or off. Without onCheck there is no message to cancel a click with:
        -- the track is drawn as a button with role=switch, on which a click or
        -- Space does nothing (and Space does not scroll the page).
        drawnTrack =
            isReadOnly
                && (case config.onCheck of
                        Just _ ->
                            False

                        Nothing ->
                            True
                   )

        -- The name is the label alone (not the hint, the error or the "Saving
        -- ..." that sit inside the label element too).
        ariaAttributes =
            [ Internal.idMaybe config.id
            , Internal.attrMaybe (Attr.attribute "aria-label") accessibleName
            , Internal.attrIf (config.label /= Nothing && config.id /= Nothing) (Attr.attribute "aria-labelledby" labelId)
            , if List.isEmpty described then
                Internal.noAttr

              else
                Attr.attribute "aria-describedby" (String.join " " described)
            , Internal.attrIf (shownError /= Nothing) (Attr.attribute "aria-invalid" "true")
            ]

        -- With an id the visible label names the switch (aria-labelledby); without
        -- one the label text itself does, so no id is shared between switches.
        accessibleName =
            case config.id of
                Just _ ->
                    config.ariaLabel

                Nothing ->
                    case config.ariaLabel of
                        Just text ->
                            Just text

                        Nothing ->
                            config.label

        thumb =
            [ Html.span [ Internal.cls [ "klar-switch__thumb" ] ] [] ]
    in
    Html.label
        [ Internal.cls
            [ "klar-switch"
            , "klar-switch--" ++ Internal.sizeSuffix config.size
            , if config.checked then
                "klar-switch--on"

              else
                ""
            , if isLoading then
                "klar-switch--loading"

              else
                ""
            , if config.disabled then
                "klar-switch--disabled"

              else
                ""
            , if isReadOnly then
                "klar-switch--readonly"

              else
                ""
            , if shownError /= Nothing then
                "klar-switch--invalid"

              else
                ""
            , if config.controlAtEnd then
                "klar-switch--control-end"

              else
                ""
            ]
        ]
        [ if drawnTrack then
            Html.button
                ([ Internal.cls [ "klar-switch__track" ]
                 , Attr.type_ "button"
                 , Attr.attribute "role" "switch"
                 , Attr.attribute "aria-checked"
                    (if config.checked then
                        "true"

                     else
                        "false"
                    )
                 , Attr.attribute "aria-readonly" "true"
                 , Attr.tabindex 0
                 ]
                    ++ ariaAttributes
                )
                thumb

          else
            Html.input
                ([ Internal.cls [ "klar-switch__input" ]
                 , Attr.type_ "checkbox"
                 , Attr.attribute "role" "switch"
                 , Attr.checked config.checked
                 , Attr.disabled config.disabled
                 , Internal.attrIf isLoading (Attr.attribute "aria-disabled" "true")
                 , Internal.attrIf isLoading (Attr.attribute "aria-busy" "true")
                 , Internal.attrIf isReadOnly (Attr.attribute "aria-readonly" "true")

                 -- While the change is being saved, or while the switch is read
                 -- only, the input keeps the focus but cannot flip, also for Space
                 -- on the keyboard: a hidden checkbox that could still flip would
                 -- disagree with the switch the user sees. The click is cancelled
                 -- and reported as the value the switch already has.
                 , case ( isLoading || isReadOnly, config.onCheck ) of
                    ( True, Just toMsg ) ->
                        Event.preventDefaultOn "click" (Decode.succeed ( toMsg config.checked, True ))

                    ( False, Just toMsg ) ->
                        Events.onCheck toMsg

                    ( _, Nothing ) ->
                        Internal.noAttr
                 ]
                    ++ ariaAttributes
                )
                []
        , if drawnTrack then
            Html.text ""

          else
            Html.span [ Internal.cls [ "klar-switch__track" ], Attr.attribute "aria-hidden" "true" ] thumb
        , if hasText then
            Html.span [ Internal.cls [ "klar-switch__text" ] ]
                [ Internal.viewMaybe
                    (\text -> Html.span ([ Internal.cls [ "klar-switch__label" ] ] ++ labelIdAttr) (FieldConfig.viewText { context = config.labelContext, label = text }))
                    config.label
                , Internal.viewMaybe
                    (\text -> Html.span [ Internal.cls [ "klar-switch__description" ], Attr.id descriptionId ] [ Html.text text ])
                    shownHint
                , Internal.viewMaybe
                    (\message ->
                        Html.span
                            [ Internal.cls [ "klar-switch__error" ]
                            , Attr.id errorId
                            ]
                            [ Html.text message ]
                    )
                    shownError
                ]

          else
            Html.text ""

        -- Always there, so that screen readers notice when its text changes (a
        -- live region that is added together with its text is often not read).
        , Html.span [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "status" ]
            [ Html.text
                (if isLoading then
                    Locale.pick config.locale { nb = "Lagrer ...", en = "Saving ..." }

                 else
                    ""
                )
            ]
        ]
