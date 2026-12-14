"""Outside services (SMS, bot check, object storage, live video), each behind a small interface.

Every adapter reads its credentials from settings and is replaceable in tests. While a
`*_simulated` flag is true nothing leaves the platform.
"""
