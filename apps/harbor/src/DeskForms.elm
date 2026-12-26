module DeskForms exposing (isDirty, leave)

{-| What is typed and not saved on the screens of `Desk`: whether there is something, and how it is given up.
-}

import Catalogue
import Desk exposing (Model)
import Page.Discussion as Discussion
import Page.Integrations
import Page.People
import Page.Policies
import Page.Recovery
import Page.Schedule
import Page.Vendor
import Pricing
import Quality
import Screen exposing (Screen(..))
import Sourcing


isDirty : Model -> Bool
isDirty model =
    Discussion.isDirty model.discussion || Sourcing.isDirty model.sourcing || Quality.isDirty model.quality || Pricing.isDirty model.pricing || Page.Schedule.isDirty model.schedule || Page.People.isDirty model.people || Page.Policies.isDirty model.policies || Page.Integrations.isDirty model.integrations || Catalogue.isDirty model.catalogue || Page.Vendor.isDirty model.vendor || Page.Recovery.isDirty model.recovery


{-| Every form that is not on this screen is dropped, and all of them for `Nothing`: what a person has
decided to leave must not ask again on the next page.
-}
leave : Maybe Screen -> Model -> Model
leave stays model =
    let
        screen =
            Maybe.withDefault ShowHome stays

        unless own drop page =
            if screen == own then
                page

            else
                drop page
    in
    { model
        | discussion =
            if stays == Nothing then
                Discussion.enter identity Nothing model.discussion |> Tuple.first

            else
                model.discussion
        , sourcing = Sourcing.leave screen model.sourcing
        , vendor = Page.Vendor.leave screen model.vendor
        , recovery = unless ShowRecovery Page.Recovery.leave model.recovery
        , quality = Quality.leave screen model.quality
        , pricing = Pricing.leave screen model.pricing
        , catalogue = Catalogue.leave screen model.catalogue
        , schedule = unless ShowSchedule Page.Schedule.leave model.schedule
        , policies = unless ShowPolicies Page.Policies.leavePage model.policies
        , integrations = unless ShowIntegrations Page.Integrations.leavePage model.integrations
        , people = unless ShowPeople Page.People.leave model.people
    }
