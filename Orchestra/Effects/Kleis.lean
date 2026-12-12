import Orchestra.Config
import Orchestra.Utils.Http

/-!
# kleis's own API, as a capability

`MonadKleis m` is the right to call kleis's own endpoints: with the issuer credential, which
mints, derives and revokes task tokens (`/.kleis/v1/tokens`, `/derive`, `/revoke`), and as the
bearer of a task token, to read what that token's sandbox needs (`/setup`, `/card`). It is not a
way to reach the world *through* kleis: that is what a sandbox does with the token it was given.

The operations are one request each and answer kleis's status and body unread. Reading an answer
— the error kleis gave, a token without a revocation id refused — is the decision code in
`Orchestra.Kleis`, so a test runs it against scripted answers instead of replacing it
(`docs/effects.md`, §3.2).

Unlike `MonadGitHubApp`, the configuration is an argument and there is an `IO` instance, as for
`MonadUsageProbe`'s token. `KleisConfig` is more than the credential: the code that decides which
token a task gets reads its TTL, grants and default spec, and whether there is a kleis at all is
`AppConfig.kleis` being set. A reader over it would hand the same value in twice. The class still
says which functions talk to kleis.

In `IO` the operations are `postAdmin` and `getAsBearer`, which `Orchestra.Kleis` called inline
before, moved here unchanged with `issuerCredential` and `base`.
-/

namespace Orchestra.Kleis

/-- `url` without a trailing slash. -/
def base (cfg : KleisConfig) : String :=
  if cfg.url.endsWith "/" then (cfg.url.dropEnd 1).toString else cfg.url

/-- The issuer credential: from {name}`KleisConfig.issuerTokenFile` when there is one, read each
    time so a credential kleisd renewed there is picked up without a restart. -/
def issuerCredential (cfg : KleisConfig) : IO String := do
  match cfg.issuerTokenFile with
  | some f =>
    let text := (← IO.FS.readFile f).trimAscii.toString
    if text.isEmpty then throw (.userError s!"kleis's issuer credential file {f} is empty")
    return text
  | none => return cfg.issuerToken

/-- POST to one of kleis's own endpoints with the issuer credential. Directly, never through a
    proxy: the daemon's environment may have one set, and this request is to the proxy itself. -/
private def postAdmin (cfg : KleisConfig) (path body : String) : IO (Nat × String) := do
  -- The body on stdin with the credential, never in argv: a derive from a token carries that
  -- token, and `/proc/<pid>/cmdline` is readable by everyone on the host (`Http.dataConfig`).
  let (status, _, out) ← Utils.Http.curlFull
    #["--noproxy", "*", "-X", "POST", "-H", "Content-Type: application/json",
      s!"{base cfg}{path}"]
    (bearer := some (← issuerCredential cfg)) (data := some body)
  return (status, out)

/-- GET one of kleis's own endpoints as the bearer of `token`. Directly, never through a proxy,
    as `postAdmin` does. -/
private def getAsBearer (cfg : KleisConfig) (path token : String) : IO (Nat × String) := do
  let (status, _, out) ← Utils.Http.curlFull #["--noproxy", "*", s!"{base cfg}{path}"]
    (bearer := some token)
  return (status, out)

end Orchestra.Kleis

namespace Orchestra

/-- Calling kleis's own endpoints. -/
class MonadKleis (m : Type → Type) where
  /-- POST `body` (JSON) to the endpoint `path` of the kleis `cfg` names, with its issuer
      credential. Answers the status and the body, whatever the status; throws when the
      credential cannot be read or no answer arrived. -/
  kleisPost : (cfg : KleisConfig) → (path body : String) → m (Nat × String)
  /-- GET the endpoint `path` as the bearer of `token`. Answers and throws as `kleisPost`. -/
  kleisGet : (cfg : KleisConfig) → (path token : String) → m (Nat × String)

export MonadKleis (kleisPost kleisGet)

instance : MonadKleis IO where
  kleisPost := Kleis.postAdmin
  kleisGet := Kleis.getAsBearer

instance (priority := low) (m n) [MonadLift m n] [MonadKleis m] : MonadKleis n where
  kleisPost c p b := liftM (kleisPost c p b : m (Nat × String))
  kleisGet c p t := liftM (kleisGet c p t : m (Nat × String))

end Orchestra
