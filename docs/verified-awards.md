# Verified awards: what the Confexon app needs to know

## The flow

1. **Chair** (Commander, committee page) picks a delegate and types an award name. Drafts are behind the chair's own PIN.
2. **Chair** sends them to the organisers. From then on the chair cannot read the names.
3. **Event admin** (Commander, Awards page) signs digitally with one click, which sends them, or sends them back. Any one admin's signature is enough.
4. The award is now `released`. The winner gets a notification, if they have an account.
5. Only a **superadmin** can change or withdraw a pick. Withdrawing deletes the row.

Statuses: `draft` → `submitted` → `released`.

## The data: `public.cmd_awards`

Read it. Do not write to it: there are no insert, update or delete grants, and Commander does all writes.

| Column | Meaning |
|---|---|
| `id` | award id |
| `event_id` | the conference (embed `events(title, event_date)`) |
| `committee_name`, `country`, `delegate_name` | as they were when picked |
| `title` | free text, **not** a fixed list |
| `status` | show only `released` in the app |
| `signer_name`, `released_at` | who signed and when |
| `signature` | fingerprint code such as `3F9A-0C21-77BE-D401` (text, **not** an image). Show it with the badge |
| `source`, `source_id` | the application or import row the delegate came from |

There is no `user_id` column. The winner is worked out from `source` and `source_id`, so someone who claims an imported record later still gets the award.

## Who can read what

- A winner: their own `released` awards.
- Event admins and superadmins: **every** award of their conferences, drafts included.
- Everyone else: nothing.

So `status = released` is **not** enough to mean "mine". An admin would see other people's awards on their own profile. Check each row with `cmd_award_mine`:

```dart
final rows = await supabase
    .from('cmd_awards')
    .select('id, title, committee_name, country, signer_name, released_at, '
        'source, source_id, events(title, event_date)')
    .eq('status', 'released')
    .order('released_at', ascending: false);

final mine = <Map<String, dynamic>>[];
for (final r in rows) {
  final ok = await supabase.rpc('cmd_award_mine', params: {
    'p_source': r['source'],
    'p_source_id': r['source_id'],
  });
  if (ok == true) mine.add(r);
}
```

## What to change in the app

- **Profile** (`lib/features/profile/profile_page.dart`): show `mine` with a **Verified** badge. Take it from this table only, never from the experience text, so nobody can type one in.
- **Experience text** (`experience_format.dart`): leave it for self-reported history. Do not copy verified awards into it, or a withdrawn award stays behind. Archiving a conference already adds a line for it, so match on the event title to avoid showing it twice.
- **Notifications** (`lib/features/notifications/notification_kinds.dart`): add two `type` values.
  - `cmd_award`: sent to the winner. Open the profile.
  - `cmd_award_submitted`: sent to event admins. Signing happens in Commander, so no in-app route is needed.

## Not possible yet

- **Other people seeing a badge.** Public profiles and organisers scoring applicants cannot read someone else's awards. `awardBonus` in `admin_score.dart` still only sees typed text. This needs a new database function that returns a given user's released awards to people allowed to see them.
- **Ranking by award name.** Names are free text. "Best Delegate", "Outstanding Delegate", "Honorable Mention" and "Future Promising" are only suggestions.

## Database migrations (in the Commander repo, already applied)

- `supabase/migrations/20261223000000_cmd_awards.sql`
- `supabase/migrations/20261223000100_cmd_award_pin.sql`
- `supabase/migrations/20261223000200_cmd_award_pin_reset_admins.sql`
- `supabase/migrations/20261223000300_cmd_award_digital_signature.sql`
