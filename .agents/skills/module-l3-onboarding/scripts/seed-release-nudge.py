"""Seed a new release-nudge.yaml from a pinned ODH manifests-config.yaml."""

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

import yaml


DIGEST = re.compile(r"sha256:[0-9a-f]{64}")


def read_yaml(path):
    data = yaml.safe_load(path.read_text())
    if not isinstance(data, dict):
        raise ValueError(f"{path}: expected a YAML mapping")
    return data


def read_params(path, missing):
    images = {}
    for line in path.read_text().splitlines():
        name, separator, image = line.partition("=")
        name = name.strip()
        if separator and name in missing:
            if name in images:
                raise ValueError(f"{path}: duplicate image key {name}")
            images[name] = image.strip()
    return images


def resolve_pin(image):
    name, _, expected_digest = image.partition("@")
    image_name = name.rsplit("/", 1)[-1]
    repository, separator, tag = image_name.partition(":")
    if (
        not re.fullmatch(r"[^@\s]+(?:@sha256:[0-9a-f]{64})?", image)
        or "/" not in name
        or not repository
        or (separator and not tag)
        or not (tag or expected_digest)
    ):
        raise ValueError(f"expected an explicit image tag or digest in params.env: {image!r}")

    try:
        digest = subprocess.check_output(
            ["skopeo", "inspect", "--no-tags", "--format", "{{.Digest}}", f"docker://{image}"],
            text=True,
            timeout=30,
        ).strip()
    except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
        raise ValueError(f"Skopeo could not inspect {image}: {error}") from error
    if not DIGEST.fullmatch(digest) or (expected_digest and digest != expected_digest):
        raise ValueError(f"Skopeo returned an unexpected digest for {image}: {digest!r}")
    repository = name.rsplit("/", 1)[0] + "/" + repository
    return f"{repository}@{digest}"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifests_config", type=Path)
    parser.add_argument("related_images", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--platform", choices=("odh", "rhoai"), required=True)
    parser.add_argument("--params-env", type=Path, help="approved overlay fallback for missing pins")
    parser.add_argument("--snapshot-image-key", help="declared controller key to seed as a self-reference")
    args = parser.parse_args()

    try:
        if args.output.exists():
            raise ValueError(f"{args.output}: already exists")
        overrides = read_yaml(args.manifests_config).get("imageOverrides")
        if not isinstance(overrides, dict):
            raise ValueError(f"{args.manifests_config}: expected an imageOverrides mapping")
        entries = read_yaml(args.related_images).get("relatedImages")
        if not isinstance(entries, list) or not entries:
            raise ValueError(f"{args.related_images}: expected a nonempty relatedImages list")

        names = []
        for entry in entries:
            name = entry.get("name") if isinstance(entry, dict) else None
            if not isinstance(name, str) or not name.strip() or name in names:
                raise ValueError(f"{args.related_images}: invalid or duplicate image name {name!r}")
            names.append(name)

        if args.snapshot_image_key and args.snapshot_image_key not in names:
            raise ValueError(f"snapshot image key is not declared: {args.snapshot_image_key}")

        pins = {}
        missing = []
        for name in names:
            if name == args.snapshot_image_key:
                pins[name] = "{{" + name + "}}"
                continue
            entry = overrides.get(name)
            image = entry.get(args.platform) if isinstance(entry, dict) else None
            base = image.get("base") if isinstance(image, dict) else None
            digest = image.get("digest") if isinstance(image, dict) else None
            if (
                isinstance(base, str)
                and re.fullmatch(r"[^@\s]+", base)
                and isinstance(digest, str)
                and DIGEST.fullmatch(digest)
            ):
                pins[name] = f"{base}@{digest}"
            else:
                missing.append(name)

        if missing and args.params_env:
            fallback = read_params(args.params_env, missing)
            for name in missing:
                if fallback.get(name):
                    pins[name] = resolve_pin(fallback[name])
                    print(f"{name}: {fallback[name]} -> {pins[name]}", file=sys.stderr)
            missing = [name for name in missing if name not in pins]

        if missing:
            raise ValueError(f"missing or invalid {args.platform} pins: {', '.join(missing)}")

        with args.output.open("x", encoding="utf-8") as output:
            json.dump({name: pins[name] for name in names}, output, indent=2)
            output.write("\n")
    except (OSError, ValueError, yaml.YAMLError) as error:
        parser.exit(1, f"{parser.prog}: {error}\n")


if __name__ == "__main__":
    main()
