# Backup facts (source of truth for the deck)

- Full database backup every night at 02:00 UTC; continuous WAL archiving between backups.
- Every backup is copied to an object storage bucket in a second region.
- Retention: 30 days per backup.
- Point-in-time recovery window: 7 days.
- Last restore drill (November): restored 3 databases (orders, billing, users) in 42 minutes.
- The public API has 3 supported versions (v1, v2, v3).
- Term decision for Hebrew copy: write "bucket" in Latin letters (ה-bucket), not a Hebrew coinage.
