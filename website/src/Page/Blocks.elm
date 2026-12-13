module Page.Blocks exposing (Model, Msg, init, update, view)

{-| Blocks: composed, copy-ready screens made only of Klar's exposed modules, each
beside its own Elm source. A block is a module in `Page/Blocks/`; the source shown is
that module's file, copied into `Page.Blocks.Source` by
`node scripts/generate-blocks-source.mjs` (`--check` fails when it is out of date), so
the code on the page is the code that was compiled to draw the block.

To add a block: write `Page/Blocks/<Name>.elm` (only `Html` and `Klar.*` imports, a
`view : Settings -> Model -> Html Msg`), run the generator, then add a field, a message
and an entry in `blocks` below.

-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.CodeBlock as CodeBlock
import Klar.Overlay as Overlay
import Klar.Settings exposing (Settings)
import Klar.Tabs as Tabs
import Page.Blocks.ErrorPages as ErrorPages
import Page.Blocks.FaqContact as FaqContact
import Page.Blocks.ForgotPassword as ForgotPassword
import Page.Blocks.KpiGrid as KpiGrid
import Page.Blocks.NotificationSettings as NotificationSettings
import Page.Blocks.ReportHeader as ReportHeader
import Page.Blocks.SignIn as SignIn
import Page.Blocks.Source as Source
import Page.Blocks.TwoFactorCode as TwoFactorCode
import Page.Blocks.UsersTable as UsersTable
import Showcase.Doc as Doc



-- MODEL


type Pane
    = Preview
    | Code


type alias Model =
    { panes : Dict String (Tabs.State Pane)
    , signIn : SignIn.Model
    , forgotPassword : ForgotPassword.Model
    , twoFactorCode : TwoFactorCode.Model
    , notifications : NotificationSettings.Model
    , users : UsersTable.Model
    , reportHeader : ReportHeader.Model
    , errorPages : ErrorPages.Model
    , faqContact : FaqContact.Model
    }


init : Model
init =
    { panes = Dict.empty
    , signIn = SignIn.init
    , forgotPassword = ForgotPassword.init
    , twoFactorCode = TwoFactorCode.init
    , notifications = NotificationSettings.init
    , users = UsersTable.init
    , reportHeader = ReportHeader.init
    , errorPages = ErrorPages.init
    , faqContact = FaqContact.init
    }


type Msg
    = PaneMsg String (Tabs.Msg Pane)
    | SignInMsg SignIn.Msg
    | ForgotPasswordMsg ForgotPassword.Msg
    | TwoFactorCodeMsg TwoFactorCode.Msg
    | NotificationsMsg NotificationSettings.Msg
    | UsersMsg UsersTable.Msg
    | ReportHeaderMsg ReportHeader.Msg
    | ErrorPagesMsg ErrorPages.Msg
    | FaqContactMsg FaqContact.Msg


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        PaneMsg slug inner ->
            let
                ( pane, cmd ) =
                    Tabs.update inner (paneState slug model)
            in
            ( { model | panes = Dict.insert slug pane model.panes }, Cmd.map (PaneMsg slug) cmd )

        SignInMsg inner ->
            SignIn.update inner model.signIn |> into (\block -> { model | signIn = block }) SignInMsg

        ForgotPasswordMsg inner ->
            ForgotPassword.update inner model.forgotPassword |> into (\block -> { model | forgotPassword = block }) ForgotPasswordMsg

        TwoFactorCodeMsg inner ->
            TwoFactorCode.update inner model.twoFactorCode |> into (\block -> { model | twoFactorCode = block }) TwoFactorCodeMsg

        NotificationsMsg inner ->
            NotificationSettings.update inner model.notifications |> into (\block -> { model | notifications = block }) NotificationsMsg

        UsersMsg inner ->
            UsersTable.update inner model.users |> into (\block -> { model | users = block }) UsersMsg

        ReportHeaderMsg inner ->
            ReportHeader.update inner model.reportHeader |> into (\block -> { model | reportHeader = block }) ReportHeaderMsg

        ErrorPagesMsg inner ->
            ErrorPages.update inner model.errorPages |> into (\block -> { model | errorPages = block }) ErrorPagesMsg

        FaqContactMsg inner ->
            FaqContact.update inner model.faqContact |> into (\block -> { model | faqContact = block }) FaqContactMsg


into : (block -> Model) -> (msg -> Msg) -> ( block, Cmd msg ) -> ( Model, Cmd Msg )
into store toMsg ( block, cmd ) =
    ( store block, Cmd.map toMsg cmd )


paneState : String -> Model -> Tabs.State Pane
paneState slug model =
    Dict.get slug model.panes |> Maybe.withDefault (Tabs.init (slug ++ "-panes") Preview)



-- THE BLOCKS


type alias Block =
    { slug : String
    , title : String
    , description : String
    , file : String
    , source : String
    , preview : Settings -> Model -> Html Msg
    }


blocks : List Block
blocks =
    [ { slug = "sign-in"
      , title = "Sign-in card"
      , description = "Email and password with show and hide, remember me, a link to reset the password, a busy button and the server's answer in an alert. Try any password; \"wrong\" gets the server error."
      , file = "SignIn.elm"
      , source = Source.signIn
      , preview = \settings model -> Html.map SignInMsg (SignIn.view settings model.signIn)
      }
    , { slug = "forgot-password"
      , title = "Forgot password"
      , description = "One field, a busy button, and a result that replaces the form and takes focus so that screen readers read it."
      , file = "ForgotPassword.elm"
      , source = Source.forgotPassword
      , preview = \settings model -> Html.map ForgotPasswordMsg (ForgotPassword.view settings model.forgotPassword)
      }
    , { slug = "two-factor-code"
      , title = "Two-factor code"
      , description = "Six boxes for a code from an authenticator app. The code is checked the moment the last box is filled; a wrong one empties the boxes and puts focus back in the first. Resend waits 30 seconds. In this example the right code is 246810."
      , file = "TwoFactorCode.elm"
      , source = Source.twoFactorCode
      , preview = \settings model -> Html.map TwoFactorCodeMsg (TwoFactorCode.view settings model.twoFactorCode)
      }
    , { slug = "notification-settings"
      , title = "Settings card with switches"
      , description = "Switches that save at once: a spinner while saving, a toast when saved, and the old value back with the reason when the server refuses. Turn on text messages to see a refusal."
      , file = "NotificationSettings.elm"
      , source = Source.notificationSettings
      , preview = \settings model -> Html.map NotificationsMsg (NotificationSettings.view settings model.notifications)
      }
    , { slug = "kpi-grid"
      , title = "KPI grid"
      , description = "Key figures with the change since last month and a trend line, where lower is better for churn and response time, and a goal as a ring."
      , file = "KpiGrid.elm"
      , source = Source.kpiGrid
      , preview = \settings _ -> KpiGrid.view settings
      }
    , { slug = "users-table"
      , title = "Users and roles"
      , description = "A member table with avatar, name and email, a role select in each row, a status badge with a filter, the last active date and a menu of row actions."
      , file = "UsersTable.elm"
      , source = Source.usersTable
      , preview = \settings model -> Html.map UsersMsg (UsersTable.view settings model.users)
      }
    , { slug = "report-header"
      , title = "Page header and account menu"
      , description = "The signed-in person with an account menu above a page header with breadcrumbs, a status badge, facts, a main action and a menu of more actions."
      , file = "ReportHeader.elm"
      , source = Source.reportHeader
      , preview = \settings model -> Html.map ReportHeaderMsg (ReportHeader.view settings model.reportHeader)
      }
    , { slug = "error-pages"
      , title = "Error pages"
      , description = "404, 500 and 503 with built-in texts in the language of the settings, a support reference, and Try again where trying again can help."
      , file = "ErrorPages.elm"
      , source = Source.errorPages
      , preview = \settings model -> Html.map ErrorPagesMsg (ErrorPages.view settings model.errorPages)
      }
    , { slug = "faq-contact"
      , title = "FAQ and contact form"
      , description = "Questions that open in place beside a contact form with validation, a list of problems after a failed submit, and the state of the send."
      , file = "FaqContact.elm"
      , source = Source.faqContact
      , preview = \settings model -> Html.map FaqContactMsg (FaqContact.view settings model.faqContact)
      }
    ]



-- VIEW


view : Settings -> Model -> Html Msg
view settings model =
    Doc.overlayHost
        { attributes = []
        , page =
            [ Doc.page
                { title = "Blocks"
                , description = "Composed screens to copy into an application: sign-in, settings, dashboards, member tables, headers, error pages and help. Each one is a single Elm module made only of Klar's exposed modules, and the source beside it is the file that draws it. Rename the module, replace the stand-in request with your own and keep the rest."
                }
                (List.map (viewBlock settings model) blocks)
            ]
        , overlays = List.map (Overlay.map NotificationsMsg) (NotificationSettings.overlays settings model.notifications)
        }


viewBlock : Settings -> Model -> Block -> Html Msg
viewBlock settings model block =
    Html.section [ Attr.class "showcase-doc__section" ]
        [ Html.div [ Attr.class "showcase-doc__section-head" ]
            [ Html.h2 [ Attr.class "showcase-doc__section-title", Attr.id block.slug, Attr.tabindex -1 ] [ Html.text block.title ]
            , Html.p [ Attr.class "showcase-doc__section-description" ] [ Html.text block.description ]
            ]
        , Tabs.view (PaneMsg block.slug)
            [ Tabs.ariaLabel block.title
            , Tabs.tabs
                [ Tabs.tab Preview "Preview"
                    |> Tabs.withPanel (\_ -> Html.div [ Attr.class "showcase-doc__stage" ] [ block.preview settings model ])
                , Tabs.tab Code "Elm source"
                    |> Tabs.withPanel
                        (\_ ->
                            CodeBlock.view
                                [ CodeBlock.language CodeBlock.elm
                                , CodeBlock.lineNumbers True
                                , CodeBlock.maxHeight 560
                                , CodeBlock.download block.file
                                , CodeBlock.settings settings
                                ]
                                { id = block.slug ++ "-source", label = block.title ++ " source", source = block.source }
                        )
                ]
            , Tabs.settings settings
            ]
            (paneState block.slug model)
        ]
