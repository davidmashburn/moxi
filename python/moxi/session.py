"""Persist a component's declared session state as JSON."""

import json
import math
import os
from dataclasses import MISSING, fields, is_dataclass
from enum import Enum
from pathlib import Path
from tempfile import NamedTemporaryFile
from typing import get_args, get_origin, get_type_hints


class SessionFile:
    """Save and restore the writable attributes described by a dataclass type."""

    def __init__(self, path, schema):
        self.path = Path(path)
        self.schema = schema
        self._fields = _schema_fields(schema)

    def save(self, component):
        """Write the declared attributes, atomically replacing any prior file."""
        snapshot = _encode_record(component, self._fields, self.schema.__name__)
        # Check domain rules on a detached copy before replacing a working save.
        self._validated_model(snapshot)
        payload = json.dumps(snapshot, allow_nan=False)
        self.path.parent.mkdir(parents=True, exist_ok=True)

        temporary = NamedTemporaryFile(
            mode="w", encoding="utf-8", dir=self.path.parent, delete=False
        )
        try:
            with temporary:
                temporary.write(payload)
            os.replace(temporary.name, self.path)
        finally:
            Path(temporary.name).unlink(missing_ok=True)

    def restore(self, component):
        """Validate and construct the snapshot before assigning component fields."""
        try:
            source = self.path.open(encoding="utf-8")
        except FileNotFoundError:
            return
        with source:
            data = json.load(
                source, object_pairs_hook=_unique_keys, parse_constant=_invalid_constant
            )

        snapshot = self._validated_model(data)
        for field, _ in self._fields:
            setattr(component, field.name, getattr(snapshot, field.name))

    def _validated_model(self, data):
        name = self.schema.__name__
        snapshot = _decode_record(data, self.schema, self._fields, name)
        # The constructor can supply defaults or change values in __post_init__.
        _encode_record(snapshot, self._fields, name)
        return snapshot


def _schema_fields(schema):
    if not isinstance(schema, type) or not is_dataclass(schema):
        raise TypeError("Session schema must be a dataclass type")
    declared = fields(schema)
    for field in declared:
        if not field.init:
            raise TypeError(f"{schema.__name__}.{field.name} must be a constructor field")
    hints = get_type_hints(schema)
    return [(field, hints[field.name]) for field in declared]


def _unique_keys(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"Duplicate session key: {key!r}")
        result[key] = value
    return result


def _invalid_constant(token):
    raise ValueError(f"Invalid JSON number: {token}")


def _encode_record(value, declared, path):
    return {
        field.name: _encode(getattr(value, field.name), annotation, f"{path}.{field.name}")
        for field, annotation in declared
    }


def _decode_record(value, schema, declared, path):
    if not isinstance(value, dict):
        raise ValueError(f"{path} must be a JSON object")
    kwargs = {}
    for field, annotation in declared:
        field_path = f"{path}.{field.name}"
        if field.name in value:
            kwargs[field.name] = _decode(value[field.name], annotation, field_path)
        elif field.default is MISSING and field.default_factory is MISSING:
            raise ValueError(f"Missing session field: {field_path}")
    return schema(**kwargs)


def _encode(value, annotation, path):
    if isinstance(annotation, type) and issubclass(annotation, Enum):
        if not isinstance(value, annotation):
            raise ValueError(f"{path} must be a member of {annotation.__name__}")
        if value.name not in annotation.__members__:
            raise ValueError(f"{path} must have a declared enum name")
        return value.name
    if isinstance(annotation, type) and is_dataclass(annotation):
        if not isinstance(value, annotation):
            raise ValueError(f"{path} must be a {annotation.__name__}")
        return _encode_record(value, _schema_fields(annotation), path)
    container = get_origin(annotation)
    if container in (list, set):
        if type(value) is not container:
            raise ValueError(f"{path} must be a {container.__name__}")
        (item_type,) = get_args(annotation)
        return [
            _encode(item, item_type, f"{path}[{index}]") for index, item in enumerate(value)
        ]
    return _primitive(value, annotation, path)


def _decode(value, annotation, path):
    if isinstance(annotation, type) and issubclass(annotation, Enum):
        if not isinstance(value, str) or value not in annotation.__members__:
            raise ValueError(f"{path} must name a member of {annotation.__name__}")
        return annotation[value]
    if isinstance(annotation, type) and is_dataclass(annotation):
        return _decode_record(value, annotation, _schema_fields(annotation), path)
    container = get_origin(annotation)
    if container in (list, set):
        if not isinstance(value, list):
            raise ValueError(f"{path} must be a JSON array")
        (item_type,) = get_args(annotation)
        items = [
            _decode(item, item_type, f"{path}[{index}]") for index, item in enumerate(value)
        ]
        if container is list:
            return items
        try:
            members = set(items)
        except TypeError as error:
            raise ValueError(f"{path} must contain hashable set members") from error
        if len(members) != len(items):
            raise ValueError(f"{path} contains duplicate set members")
        return members
    return _primitive(value, annotation, path)


def _primitive(value, annotation, path):
    if annotation is float:
        if type(value) in (int, float):
            try:
                number = float(value)
            except OverflowError:
                pass
            else:
                if math.isfinite(number):
                    return number
        raise ValueError(f"{path} must be a finite number")
    if annotation in (bool, int, str, type(None)):
        if type(value) is annotation:
            return value
        raise ValueError(f"{path} must be a {annotation.__name__}")
    raise TypeError(f"Unsupported session field type at {path}: {annotation!r}")
