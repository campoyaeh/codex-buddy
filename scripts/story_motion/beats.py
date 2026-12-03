"""Contracts shared by production story compilers and disk validation."""
from itertools import groupby

FPS = 24
BEAT_TICKS = 48
BEATS = ('准备', '行动', '意外', '化解', '归位')
STORY_TICKS = BEAT_TICKS * len(BEATS)


def check_exposures(schedule):
    assert len(schedule) == STORY_TICKS, 'five two-second beats required'
    assert schedule[0] == schedule[-1] == 0, 'loop must return to first drawing'
    lengths = [sum(1 for _ in group) for _, group in groupby(schedule)]
    assert max(lengths) <= 8 and lengths[0] + lengths[-1] <= 8, 'held image exceeds eight ticks'
    return max(lengths), lengths[0] + lengths[-1]


def storyboard_ticks(events, schedule):
    """Use distinct actual exposures and progressively later body poses."""
    choices = []
    for start in range(0, STORY_TICKS, BEAT_TICKS):
        ticks = range(start, start + BEAT_TICKS)
        changes = [t for t in ticks if t == start or events[t]['pose'] != events[t - 1]['pose']]
        assert len({events[t]['pose'] for t in changes}) >= 4, 'four progressive poses per beat'
        row = []
        for column in range(4):
            target = start + (BEAT_TICKS - 1) * column / 3
            candidates = [t for t in changes if not row or t > row[-1]]
            candidates = [t for t in candidates if events[t]['pose'] not in {events[q]['pose'] for q in row}
                          and schedule[t] not in {schedule[q] for q in row}]
            viable = [t for t in candidates if len({events[q]['pose'] for q in changes if q > t}
                                                   - {events[x]['pose'] for x in row} - {events[t]['pose']}) >= 3 - column]
            assert viable, 'storyboard needs four different chronological drawings'
            row.append(min(viable, key=lambda t: abs(t - target)))
        choices.append(row)
    return choices


def check_pose_order(events):
    groups = [(pose, list(group)) for pose, group in groupby(events, key=lambda e: e['pose'])]
    assert max(len(group) for _,group in groups)<=7, 'a body drawing was held for longer than seven ticks'
    if groups[0][0] == groups[-1][0]:
        assert len(groups[0][1])+len(groups[-1][1])<=8, 'body drawing is held across the seam'
    for left, middle, right in zip(groups, groups[1:], groups[2:]):
        if left[0] == right[0] and len(middle[1]) <= 8:
            assert all(e.get('periodic', False) for e in middle[1]), 'unexpected body-pose reversal'
