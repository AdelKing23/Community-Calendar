# Edge function sources (t295)

Copied from the live Supabase project `fujngeynyosnplviyvbg` on 20 Nov 2026 so they have git history (audit N12).
Secrets are read from environment variables only; none are stored here.

| Function | Live version on 20 Nov | verify_jwt | Repo copy |
|---|---|---|---|
| verify-apple-business-subscription | v21 | true | same as live |
| create-checkout-session | v5 | true | same as live (header comment says "DRAFT — not deployed", which is stale: it is live) |
| create-portal-session | v1 | true | same as live |
| complete-account-deletion | v2 | true | **changed in t295**: adds self-service deletion (needs docs/db/t295_05 first). NOT deployed yet. |
| stripe-webhook | v6 | false (Stripe signature) | same as live |
| send-push-notifications | v11 | false (x-push-dispatch-secret) | same as live |
| apple-app-store-notifications | v12 | false (re-verified with Apple) | same as live |

Deploy one function (only with Isaac's OK): `supabase functions deploy <name> --project-ref fujngeynyosnplviyvbg`
(keep `--no-verify-jwt` for the three verify_jwt=false functions).
