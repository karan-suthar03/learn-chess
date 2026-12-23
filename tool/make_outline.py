#!/usr/bin/env python3
"""Writes assets/course/outline.json: every stage, unit and lesson with its
title, goal, step counts and review patterns, but no exercises.

The app opens with this one small file and fetches a unit's exercises only
when a lesson in it is opened. Run it after changing any unit file:

    python3 tool/make_outline.py

test/course_outline_test.dart fails when the outline is out of date.
"""
import json
import os

ROOT = os.path.join(os.path.dirname(__file__), '..', 'assets', 'course')


def lesson_outline(l):
    tasks = [e for e in l['exercises'] if e['type'] != 'show']
    out = {'id': l['id'], 'title': l['title'], 'goal': l['goal']}
    if l.get('intro') is not None:
        out['intro'] = l['intro']
    if l.get('checkpoint'):
        out['checkpoint'] = True
    out['steps'] = len(l['exercises'])
    out['tasks'] = len(tasks)
    out['patterns'] = sorted({e['pattern'] for e in tasks if e.get('pattern')})
    return out


def main():
    with open(os.path.join(ROOT, 'index.json')) as f:
        index = json.load(f)
    stages = []
    for s in index['stages']:
        units = []
        for file in s['units']:
            path = os.path.join(ROOT, file)
            if not os.path.exists(path):
                continue  # listed but not written yet
            with open(path) as f:
                u = json.load(f)
            units.append({
                'file': file,
                'id': u['id'],
                'title': u['title'],
                'subtitle': u.get('subtitle', ''),
                'icon': u.get('icon', 'p'),
                'lessons': [lesson_outline(l) for l in u['lessons']],
            })
        if not units:
            continue
        stage = {k: s[k] for k in ('id', 'number', 'title', 'band', 'description')}
        stage['units'] = units
        stages.append(stage)
    with open(os.path.join(ROOT, 'outline.json'), 'w') as f:
        json.dump({'stages': stages}, f, ensure_ascii=False, separators=(',', ':'))
        f.write('\n')


if __name__ == '__main__':
    main()
