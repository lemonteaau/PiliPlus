"""Writes the body of a fork release, in Chinese: this fork's own changes
first, then upstream's notes. The users all read Chinese.

The fork's changes come from .github/release-notes.md, written by hand with
every change users can notice. They are left out when the file is the same
as at the previous release, i.e. nothing new was written since.
"""

import argparse
import re

UPSTREAM = 'https://github.com/bggRGjQaUbCoE/PiliPlus'


def read(path):
    if not path:
        return ''
    try:
        with open(path, encoding='utf-8') as f:
            return f.read()
    except FileNotFoundError:
        return ''


def fork_changes(text):
    # The file explains itself in an HTML comment; the rest is the notes.
    return re.sub(r'<!--.*?-->', '', text, flags=re.S).strip()


def upstream_notes(text):
    text = text.replace('\r\n', '\n').strip()

    # "#3463 by @a co-by @b": credit without pinging anyone from this fork.
    def credit(m):
        names = [m[1], *re.findall(r'@([\w-]+)', m[2])]
        return '（' + '、'.join(names) + '）'

    text = re.sub(r' by @([\w-]+)((?: co-by @[\w-]+)*)', credit, text)
    text = re.sub(r'(^|\s)@([\w-]+)', r'\1\2', text)
    # Issue numbers are upstream's; here they would point at this fork.
    return re.sub(
        r'(?<![\w/\[])#(\d+)', rf'[#\1]({UPSTREAM}/issues/\1)', text
    )


def main():
    p = argparse.ArgumentParser()
    p.add_argument('--upstream-tag', required=True)
    p.add_argument('--upstream-commit', required=True)
    p.add_argument('--repo', required=True)
    p.add_argument('--commit', required=True)
    p.add_argument('--passed', required=True)
    p.add_argument('--missing', default='')
    p.add_argument('--upstream-notes')
    p.add_argument('--fork-notes')
    p.add_argument('--previous-fork-notes')
    a = p.parse_args()

    fork = fork_changes(read(a.fork_notes))
    if fork == fork_changes(read(a.previous_fork_notes)):
        fork = ''
    upstream = upstream_notes(read(a.upstream_notes))
    builds = f'本次构建：{a.passed}'
    if a.missing:
        builds += f'；构建失败、未包含：{a.missing}'

    print(f'基于上游 PiliPlus {a.upstream_tag} 的个人修改版。')
    print()
    print('## 本版修改')
    print()
    print(fork or '本版没有自己的修改，只同步了上游代码。')
    print()
    print(f'## 上游 {a.upstream_tag} 更新内容')
    print()
    print(upstream or '上游这一版没有写更新说明。')
    print()
    print('---')
    print()
    print(builds)
    print()
    print(
        f'[上游提交]({UPSTREAM}/commit/{a.upstream_commit}) · '
        f'[上游发布页]({UPSTREAM}/releases/tag/{a.upstream_tag}) · '
        f'[本版源码](https://github.com/{a.repo}/commit/{a.commit})'
    )


if __name__ == '__main__':
    main()
