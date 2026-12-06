"""Test SMTP sink: stores every message it receives as /out/<n>.eml (runs in python:slim with aiosmtpd)."""
import asyncio, itertools, os
from aiosmtpd.controller import Controller

n = itertools.count(1)

class Handler:
    async def handle_DATA(self, server, session, envelope):
        with open('/out/%d.eml' % next(n), 'wb') as f:
            f.write(envelope.content)
        return '250 stored'

Controller(Handler(), hostname='0.0.0.0', port=1025).start()
print('sink ready', flush=True)
asyncio.get_event_loop().run_forever()
