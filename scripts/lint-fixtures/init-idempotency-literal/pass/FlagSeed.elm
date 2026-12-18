module FlagSeed exposing (initModel)

import Klar.Api as Api


initModel flags =
    { idempotency = Api.initIdempotency flags.seed }
