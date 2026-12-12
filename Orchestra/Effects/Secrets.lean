import Orchestra.Config

/-!
# Reading `secrets.json`, as a capability

`MonadSecrets m` reads the operator's secrets: the `(key, value)` pairs of `secrets.json` that
`{{key}}` references name. They are read when they are used rather than passed in as a value
(`docs/effects.md`, §3.4), so that a task's `kleis_token` reference is looked up at its launch and
the queue never holds the token; the class is what lets a test hand those values in without a
config directory.

In `IO` the operation is `loadSecrets`.
-/

namespace Orchestra

/-- Reading the operator's secrets. -/
class MonadSecrets (m : Type → Type) where
  /-- Every secret, as `(key, value)`; none when there is no `secrets.json`. Throws when the file
      is there and malformed. -/
  operatorSecrets : m (List (String × String))

export MonadSecrets (operatorSecrets)

instance : MonadSecrets IO where
  operatorSecrets := loadSecrets

instance (priority := low) (m n) [MonadLift m n] [MonadSecrets m] : MonadSecrets n where
  operatorSecrets := liftM (operatorSecrets : m (List (String × String)))

end Orchestra
