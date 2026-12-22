"""Locked-compiler replay contract."""

from fixture import check, original


def main() raises:
    check(original)
