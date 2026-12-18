module LiteralSeed exposing (initModel)

import Klar.Api as Api


initModel =
    { idempotency = Api.initIdempotency "static-app-seed" }
