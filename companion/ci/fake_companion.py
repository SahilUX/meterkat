"""Run the actual CLI with one fake provider and no credential or cost scans."""
import datetime
import sys

sys.path.insert(0, sys.argv.pop(1))
import meterkat


def fake_usage():
    reset = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(hours=1)
    return meterkat.provider_result("openai", "ChatGPT", plan="plus", windows=[
        meterkat.make_window("five_hour", "session", "5-hour", 11, reset.isoformat(), 18000),
    ])


meterkat.PROVIDERS = [("openai", "ChatGPT", fake_usage)]
meterkat.api_cost.estimates = lambda **kwargs: {}
sys.exit(meterkat.main())
