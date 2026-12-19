"""Run with `xvfb-run -a -s '-screen 0 1000x900x24' python tests/window.py` from desktop/. No real mic or diary."""
import datetime as dt
import json
import os
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import subprocess as sp
import tempfile
import threading
import time
import uuid


now = dt.datetime.now().astimezone()
day = str((now - dt.timedelta(hours=4)).date())
logs = [dict(id=str(uuid.uuid4()), datetime=now.isoformat(), diary_day=day, name=name,
             calories=kcal, protein=protein) for name, kcal, protein in [
    ("Eggs · 2 large", 144, 12.6), ("Sourdough toast · 1 slice", 95, 4), ("Greek yogurt · 170 g", 110, 17)]]
batch = dict(id=str(uuid.uuid4()), name="Pea soup", variant="", weight_g=800,
             ingredients=[dict(name="Peas", grams=400, basis_g=100, calories=80, protein_g=5)])
recipes, lookups = [], []
plans = [str(uuid.uuid4()) for _ in range(3)]
requests, applied, refreshes = [], [], []
question = 'How many grams of pea soup?'
reply = f'Pea soup\nCarry asked: {question}\nMy answer: 200 g'


class Handler(BaseHTTPRequestHandler):
    def reply(self, data):
        assert self.headers['Authorization'] == 'Bearer fixture'
        self.send_response(200)
        self.end_headers()
        self.wfile.write(json.dumps(data).encode())

    def do_GET(self):
        if self.path == '/logs':
            refreshes.append(len(applied))
        self.reply({'/logs': logs, '/recipes': recipes}[self.path])

    def do_POST(self):
        data = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        if self.path == '/check-recipe':
            item = data['ingredients'][0]
            lookups.append(item['name'])
            item.update(calories=80, protein_g=5, source='https://example.org/peas')
            return self.reply(data)
        if self.path == '/interpret':
            if data['recipe']:
                assert data == {'recipe': True, 'text': 'Pea soup'}
                return self.reply(dict(foods=[], portions=[], batch=batch))
            text = data['text']
            assert data['voice'] and data['timezone'] and data['day'] == data['today'] == day
            requests.append(text)
            plan = dict(lines=[], destructive=False)
            if text == 'Banana':
                return self.reply(dict(foods=[dict(name='Banana', calories=95, protein=1.3)], portions=[]))
            if text == 'Pea soup':
                plan.update(question=question)
            elif text == reply:
                plan.update(id=plans[0], lines=['Add pea soup · 200 g'])
            elif text == reply + '\nFollow-up: Actually 250 g':
                plan.update(id=plans[1], lines=['Add pea soup · 250 g · 100 kcal · 6.3 g protein',
                                              'Today · 554 kcal · 41.2 g protein'])
            elif text == 'Remove soup':
                plan.update(id=plans[2], destructive=True, lines=['Delete pea soup · 250 g',
                                                                 'Today · 454 kcal · 34.9 g protein'])
            else:
                assert text == 'Protein today?'
                plan.update(answer='You have logged 34.9 g of protein today.')
            return self.reply(dict(foods=[dict(name='Ignore me')], portions=[], voice=plan))
        if self.path == '/voice/apply':
            assert self.headers['Authorization'] == 'Bearer fixture'
            assert data == {'id': plans[len(applied) + 1]}
            applied.append(data['id'])
            if data['id'] == plans[1]:
                logs.append(dict(logs[-1], id=str(uuid.uuid4()), name='Pea soup', calories=100, protein=6.3))
            else:
                logs.pop()
            self.send_response(204)
            self.end_headers()
            return
        assert self.path == '/commit'
        if recipes:
            assert data['links'] == [dict(id=data['rows'][0]['id'], batch_id=batch['id'])]
            assert 'batch_id' not in data['rows'][0]
        else:
            assert 'links' not in data
        logs.extend(data['rows'])
        if data['batch']:
            recipes.append(data['batch'])
        self.reply(None)

    def do_DELETE(self):
        assert self.path == '/logs/' + logs[-1]['id']
        logs.pop()
        self.reply(None)


def x(*args):
    return sp.check_output(['xdotool', *args], text=True, timeout=6).strip()


def shot(name):
    time.sleep(.4)
    if os.getenv('CARRY_SHOTS'):
        sp.run(['import', '-window', window, str(Path(os.environ['CARRY_SHOTS']) / f'{name}.png')], check=True)


def click(a, b):
    x('mousemove', '--window', window, str(a), str(b), 'click', '1')
    time.sleep(.2)


with tempfile.TemporaryDirectory() as tmp, HTTPServer(('127.0.0.1', 0), Handler) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    for tool, body in [('ffmpeg', 'for arg do file=$arg; done; head -c 256 /dev/zero > "$file"; read stop'),
                       ('superwhisper', '''if [ "$1" = transcribe ]; then
    echo '{"ok":true,"session_id":5}'
else
    echo '{"session_id":5,"text":"Pea soup"}'
fi''')]:
        exe = Path(tmp) / tool
        exe.write_text('#!/bin/sh\n' + body + '\n')
        exe.chmod(0o700)
    env = dict(os.environ, CARRY_TEST_PORT=str(server.server_port), PATH=tmp + ':' + os.environ['PATH'])
    env.pop('WAYLAND_DISPLAY', None)
    env.pop('WAYLAND_SOCKET', None)
    proc = sp.Popen(['cargo', 'test', '--release', 'window_fixture', '--', '--ignored', '--nocapture'], env=env)
    try:
        window = x('search', '--sync', '--onlyvisible', '--name', 'Carry the Calories').splitlines()[0]
        x('windowsize', window, '480', '715')
        x('windowmove', window, '0', '0')
        x('windowfocus', window)
        shot('note')
        click(444, 51)
        shot('settings')
        x('key', 'Escape')
        time.sleep(.2)
        x('key', 'ctrl+n')
        time.sleep(.25)
        for item in ['Banana', '105', '1.3']:
            x('type', item)
            x('key', 'Tab')
        shot('manual')
        x('key', 'Return')
        shot('added')
        assert len(logs) == 4 and logs[-1]['name'] == 'Banana' and logs[-1]['protein'] == 1.3, logs
        x('key', 'ctrl+z')
        shot('undone')
        assert len(logs) == 3
        x('key', 'ctrl+t')
        time.sleep(.2)
        x('type', 'Banana')
        x('key', 'Return')
        shot('meal')
        click(326, 184)
        x('key', 'ctrl+a')
        x('type', '105')
        shot('corrected')
        x('key', 'Return')
        time.sleep(.5)
        assert len(logs) == 4 and logs[-1]['calories'] == 105
        click(410, 604)
        shot('book')
        click(230, 605)
        shot('new-batch')
        x('type', 'Soup')
        click(73, 358)
        shot('ingredient')
        x('type', 'Peas')
        x('key', 'Tab')
        x('type', '400')
        click(78, 503)
        shot('lookup')
        x('key', 'Return')
        shot('ingredient-added')
        assert lookups == ['Peas']
        x('key', 'Escape')
        time.sleep(.3)
        click(230, 660)
        shot('listening')
        click(290, 660)
        shot('review')
        assert not recipes
        x('key', 'Return')
        time.sleep(.4)
        assert len(recipes) == 1 and len(logs) == 4
        click(400, 604)
        click(100, 197)
        x('type', '1/4')
        shot('portion')
        x('key', 'Return')
        shot('review-portion')
        x('key', 'Return')
        shot('saved')
        assert len(logs) == 5 and logs[-1]['calories'] == 80 and logs[-1]['protein'] == 5
        click(90, 380)
        shot('edit')
        click(65, 474)
        click(65, 474)
        assert len(logs) == 4
        x('key', 'ctrl+d')
        time.sleep(.4)
        x('key', 'Return')
        shot('question')
        assert requests[-1] == 'Pea soup'
        x('type', '200 g')
        x('key', 'Return')
        shot('proposal')
        assert requests[-1] == reply and not applied
        click(123, 665)  # Revise before saving
        x('type', 'Actually 250 g')
        x('key', 'Return')
        shot('revision')
        assert requests[-1].endswith('Actually 250 g') and not applied
        x('key', 'Return')
        shot('applied')
        assert applied == [plans[1]] and refreshes[-1] == 1 and len(logs) == 5
        for cancel in [True, False]:
            x('key', 'ctrl+t')
            time.sleep(.2)
            x('type', 'Remove soup')
            x('key', 'Return')
            time.sleep(.4)
            x('key', 'Return')
            shot('confirm')
            assert applied == [plans[1]] and len(logs) == 5
            x('key', 'Escape' if cancel else 'Return')
            time.sleep(.4)
        assert applied == plans[1:] and refreshes[-1] == 2 and len(logs) == 4
        x('key', 'ctrl+t')
        time.sleep(.2)
        x('type', 'Protein today?')
        x('key', 'Return')
        shot('answer')
        assert requests[-1] == 'Protein today?'
        x('key', 'Return')
        x('key', 'Escape')
        time.sleep(.2)
        assert applied == plans[1:] and len(logs) == 4
        for ago, kcal in [(1, 1400), (3, 1800), (4, 1600)]:
            logs.append(dict(logs[0], id=str(uuid.uuid4()), calories=kcal, protein=kcal/10,
                             diary_day=str(dt.date.fromisoformat(day) - dt.timedelta(days=ago))))
        x('key', 'ctrl+r')
        time.sleep(.4)
        click(420, 660)
        shot('past')
        click(421, 182)
        shot('protein')
        x('key', 'ctrl+q')
        assert proc.wait(timeout=4) == 0
    finally:
        if proc.poll() is None:
            proc.terminate()
