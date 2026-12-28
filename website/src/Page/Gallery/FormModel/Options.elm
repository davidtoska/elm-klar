module Page.Gallery.FormModel.Options exposing (Model, Msg, init, update, view)

{-| Gallery: `Form.select` and `Form.multiSelect` whose options come from a
server. One switch shows every state of the `Remote` the options are given as:
data, loading, failed with "Try again", empty, refreshing and old data.
-}

import Html exposing (Html)
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.MultiSelect as MultiSelect
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Text as Text
import Showcase.Config as Config
import Showcase.Options as Options
import Time


type CarrierId
    = CarrierId String


type ZoneId
    = ZoneId Int


type alias Fields =
    { carrier : Form.Field (Maybe CarrierId)
    , zones : Form.Field (List ZoneId)
    }


type alias Booking =
    { carrier : CarrierId
    , zones : List ZoneId
    }


carrierIds : Ids CarrierId
carrierIds =
    Ids.make { toKey = \(CarrierId key) -> key, fromKey = Just << CarrierId }


zoneIds : Ids ZoneId
zoneIds =
    Ids.make { toKey = \(ZoneId n) -> String.fromInt n, fromKey = Maybe.map ZoneId << String.toInt }


form : Form.Form () Fields Booking
form =
    Spec.define "booking-options" Fields Booking
        |> Spec.with (Spec.choice carrierIds "Carrier" |> Spec.required)
        |> Spec.with (Spec.choices zoneIds "Delivery zones" |> Spec.atLeast 1)
        |> Spec.build


f : Fields
f =
    Form.fields form


carriers : List (Select.Option CarrierId)
carriers =
    [ Select.option (CarrierId "nordic") "Nordic Freight"
    , Select.option (CarrierId "harbor") "Harbor Lines"
    , Select.option (CarrierId "rail") "Rail Express"
    ]


zones : List (Select.Option ZoneId)
zones =
    [ Select.option (ZoneId 1) "Zone 1, city"
    , Select.option (ZoneId 2) "Zone 2, suburbs"
    , Select.option (ZoneId 3) "Zone 3, countryside"
    , Select.option (ZoneId 4) "Zone 4, islands"
    ]


type OptionState
    = Data
    | Loading
    | Failed
    | Empty
    | Refreshing
    | Old


type alias Model =
    { form : Form.State ()
    , optionState : OptionState
    }


type Msg
    = FormMsg Form.Msg
    | StateChosen OptionState
    | Retry


init : Model
init =
    { form = Form.init form, optionState = Data }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        FormMsg inner ->
            Form.update form inner model.form |> Tuple.mapBoth (\s -> { model | form = s }) (Cmd.map FormMsg)

        StateChosen state ->
            ( { model | optionState = state }, Cmd.none )

        Retry ->
            ( { model | optionState = Data }, Cmd.none )


remote : OptionState -> List a -> Remote (List a)
remote state options =
    case state of
        Data ->
            Remote.Loaded options

        Loading ->
            Remote.Loading

        Failed ->
            Remote.Failed (Remote.problem Remote.network)

        Empty ->
            Remote.Loaded []

        Refreshing ->
            Remote.refresh (Remote.Loaded options)

        Old ->
            Remote.refreshWith (Remote.Loaded options) (Err (Remote.problem Remote.network)) (Time.millisToPosix 0)


{-| What the state shows, in one sentence.
-}
description : OptionState -> String
description state =
    case state of
        Data ->
            "data: the lists open with their options."

        Loading ->
            "loading: both fields say that their options are loading."

        Failed ->
            "failed: both lists show the problem with “Try again”."

        Empty ->
            "empty: the answer was an empty list, so the lists say there is nothing to choose."

        Refreshing ->
            "refreshing: the options stay usable, marked busy, while a new copy is on its way."

        Old ->
            "old data: the last refresh failed, so the options stay under a notice with “Try again”."


{-| The text under the switch.
-}
describe : OptionState -> String
describe state =
    "Showing " ++ description state ++ " “Try again” loads the options again."


view : Config.Config -> Locale -> Model -> Html Msg
view playground locale model =
    let
        v =
            Form.bind locale FormMsg form model.form
    in
    Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3) ]))
        [ Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "wrap" Layout.wrap ]))
            (List.map
                (\( title, state ) ->
                    Options.buttonView playground
                        (Options.klarButton playground
                            (List.concat
                                [ Config.keep playground "Button" "small" Button.small
                                , Config.keep playground "Button" "pressed" (Button.pressed (model.optionState == state))
                                , Config.keep playground "Button" "onClick" (Button.onClick (StateChosen state))
                                ]
                            )
                        )
                        title
                )
                [ ( "Data", Data ), ( "Loading", Loading ), ( "Failed", Failed ), ( "Empty", Empty ), ( "Refreshing", Refreshing ), ( "Old data", Old ) ]
            )
        , Text.caption (describe model.optionState)
        , FormLayout.view (Options.klarFormLayout playground (List.concat [ Config.keep playground "Form.Layout" "id" (FormLayout.id "booking-options") ]))
            [ FormLayout.grid 2
                [ Form.select v
                    f.carrier
                    (Config.remote playground "Select" "remote" (remote model.optionState carriers))
                    [ Select.onRetry Retry ]
                , Form.multiSelect v
                    f.zones
                    (Config.remote playground "MultiSelect" "remote" (remote model.optionState zones))
                    [ MultiSelect.onRetry Retry ]
                ]
            ]
        ]
