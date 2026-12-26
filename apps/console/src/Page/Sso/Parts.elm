module Page.Sso.Parts exposing (facts, outsideList)

{-| What the page of single sign-on shows and nobody writes: the saved connection, and the members a requirement
would leave outside.
-}

import Api.Sso exposing (Connection)
import Context exposing (Context)
import Copy.Sso as Texts
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme


{-| Who has an address outside the verified domains, at most five by name.
-}
outsideList : Locale -> Connection -> List (Html msg)
outsideList locale connection =
    let
        shown =
            List.take 5 connection.outside.members

        more =
            connection.outside.count - List.length shown
    in
    Text.paragraph (Texts.outside locale connection.outside.count)
        :: List.map (\person -> Text.caption (person.name ++ " · " ++ person.email)) shown
        ++ (if more > 0 then
                [ Text.caption (Texts.outsideMore locale more) ]

            else
                []
           )


certificateTone : String -> Theme.Tone
certificateTone state =
    case state of
        "valid" ->
            Theme.Success

        "expiring" ->
            Theme.Warning

        _ ->
            Theme.Danger


{-| What is saved. With the form under it, only what the form does not show: what the certificate says.
-}
facts : Context -> Bool -> Connection -> List (Html msg)
facts context editable connection =
    let
        locale =
            Settings.locale context.settings
    in
    if connection.status == "none" then
        []

    else
        [ DescriptionList.view [ DescriptionList.labelBeside, DescriptionList.settings context.settings ]
            ((if editable then
                []

              else
                [ DescriptionList.text (Texts.entityId locale) connection.entityId
                , DescriptionList.text (Texts.ssoUrl locale) connection.ssoUrl
                ]
             )
                ++ (case connection.certificate of
                        Just certificate ->
                            [ DescriptionList.text (Texts.subject locale) certificate.subject
                            , DescriptionList.text (Texts.fingerprint locale) certificate.fingerprint
                            , DescriptionList.text (Texts.validFrom locale) (Settings.dateTime context.settings certificate.notBeforeAt)
                            , DescriptionList.html (Texts.expires locale)
                                (Layout.row [ Layout.gap 2, Layout.wrap ]
                                    [ Text.text (Settings.dateTime context.settings certificate.notAfterAt)
                                    , Badge.status (certificateTone certificate.state) (Texts.certificateState locale certificate.state)
                                    ]
                                )
                            ]

                        Nothing ->
                            []
                   )
            )
        ]
