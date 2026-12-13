import os
import sys
import tomllib
from pathlib import Path

DEFAULT_WINDOWS = ["ai-agent", "code", "console"]
TEMPLATE = 'windows = ["ai-agent", "code", "console"]\n'
TOP_KEYS = {"windows", "projects"}
PROJECT_KEYS = {"windows", "main_branch"}


def windows_problem(value: object, where: str) -> list[str]:
    if not isinstance(value, list) or not value:
        return [f"{where}: windows must be a list with at least one name"]

    if any(not isinstance(name, str) or not name.strip() or "\n" in name for name in value):
        return [f"{where}: every window name must be non-empty text"]

    return []


def project_problems(path: str, project: object) -> list[str]:
    where = f'project "{path}"'

    if not isinstance(project, dict):
        return [f"{where}: must be a table"]

    found = [f"{where}: unknown setting '{key}'" for key in sorted(set(project) - PROJECT_KEYS)]

    if not Path(path).expanduser().is_absolute():
        found.append(f"{where}: the path must start with / or ~")

    if "windows" in project:
        found.extend(windows_problem(project["windows"], where))

    if "main_branch" in project and (not isinstance(project["main_branch"], str) or not project["main_branch"]):
        found.append(f"{where}: main_branch must be a branch name")

    return found


def problems(config: dict) -> list[str]:
    found = [f"unknown setting '{key}'" for key in sorted(set(config) - TOP_KEYS)]
    projects = config.get("projects", {})

    if "windows" in config:
        found.extend(windows_problem(config["windows"], "top level"))

    if not isinstance(projects, dict):
        return [*found, "projects must be tables such as [projects.\"~/Dev/app\"]"]

    for path, project in projects.items():
        found.extend(project_problems(path, project))

    return found


def missing_folders(config: dict) -> list[str]:
    return [
        f'project "{path}": the folder does not exist'
        for path in config.get("projects", {})
        if not Path(path).expanduser().is_dir()
    ]


def load(file: Path) -> dict:
    if not file.exists():
        return {}

    return tomllib.loads(file.read_text())


def project_settings(config: dict, project: str) -> dict:
    wanted = os.path.realpath(project)

    for path, settings in config.get("projects", {}).items():
        if os.path.realpath(Path(path).expanduser()) == wanted:
            return settings

    return {}


def report(file: Path, found: list[str]) -> int:
    for problem in found:
        print(f"ERROR: {file}: {problem}", file=sys.stderr)

    if found:
        print("  fix: zzd tmux config --worktree", file=sys.stderr)
        return 1

    return 0


def main(argv: list[str]) -> int:
    command, file = argv[0], Path(argv[1])

    if command == "create":
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(TEMPLATE)
        return 0

    try:
        config = load(file)
    except (tomllib.TOMLDecodeError, UnicodeDecodeError, OSError) as error:
        return report(file, [str(error)])

    found = problems(config)

    match command:
        case "check":
            if not found:
                found = missing_folders(config)

            return report(file, found)
        case "read":
            if found:
                return report(file, found)

            settings = project_settings(config, argv[2])
            print(settings.get("main_branch", ""))
            print("\n".join(settings.get("windows", config.get("windows", DEFAULT_WINDOWS))))
            return 0
        case _:
            print(f"ERROR: unknown command: {command}", file=sys.stderr)
            return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
