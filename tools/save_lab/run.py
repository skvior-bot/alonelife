"""Run AloneLife's save test in a disposable project. Python 3.9+, Godot 4.7.2."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import uuid


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('godot', type=Path, help='Path to the Godot executable')
    cli.add_argument('--check', action='store_true', help='Run headless regression checks')
    args = cli.parse_args()
    engine = args.godot.resolve(strict=True)
    here = Path(__file__).resolve().parent
    source = here.parents[1]
    root = Path(tempfile.mkdtemp(prefix='alone-save-lab-')).resolve()
    project = root / 'project'
    project.mkdir()
    lab_name = 'AloneLife-SaveLab-' + uuid.uuid4().hex
    env = dict(os.environ)
    for key in ('HOME', 'APPDATA', 'LOCALAPPDATA', 'XDG_DATA_HOME', 'XDG_CONFIG_HOME',
                'XDG_CACHE_HOME', 'XDG_STATE_HOME', 'XDG_RUNTIME_DIR', 'TMP', 'TEMP', 'TMPDIR'):
        directory = root / key.lower()
        directory.mkdir(mode=0o700)
        env[key] = str(directory)
    data = Path(env['APPDATA' if os.name == 'nt' else 'XDG_DATA_HOME'])
    user = data / lab_name
    env.update(ALONELIFE_LAB_PROJECT=project.as_posix(), ALONELIFE_LAB_USER=user.as_posix())
    print('Test project:', project, '\nExpected user://:', user, flush=True)
    for rel in ('scenes/save_test.tscn', 'scripts/save_manager.gd', 'scripts/save_data.gd',
                'scripts/save_test.gd', 'scripts/save_manager.gd.uid', 'scripts/save_data.gd.uid',
                'scripts/save_test.gd.uid', 'fonts/LXGWWenKai-Medium.ttf', 'fonts/LXGWWenKai-Medium.ttf.import'):
        dest = project / rel
        dest.parent.mkdir(exist_ok=True, parents=True)
        shutil.copyfile(source / rel, dest)
    shutil.copyfile(here / 'check.gd', project / 'check.gd')
    # Only the storage singleton is needed. No settings or production UI autoload.
    (project / 'project.godot').write_text(f'''config_version=5
[application]
config/name="{lab_name}"
config/use_custom_user_dir=true
config/custom_user_dir_name="{lab_name}"
run/main_scene="res://scenes/save_test.tscn"
[autoload]
SaveManager="*res://scripts/save_manager.gd"
[rendering]
renderer/rendering_method="gl_compatibility"
''', encoding='utf-8')
    def launch(*flags, override=None):
        subprocess.run([str(engine), '--path', str(project), *flags], cwd=root,
                       env=env if override is None else override, check=True)
    launch('--headless', '--import')
    if args.check:
        # A marker in a *synthetic* stand-in for the production user directory.
        control = data / ('Godot' if os.name == 'nt' else 'godot') / 'app_userdata/Alonelife'
        control.mkdir(parents=True, exist_ok=False)
        files = {name: ('CONTROL ' + name).encode() for name in ('save_data_1.json', 'auto_save_data_1.json', 'settings.cfg')}
        for name, contents in files.items():
            (control / name).write_bytes(contents)
        for phase in ('deny', 'run', 'restart'):
            launch('--headless', '--script', 'res://check.gd', '--', phase,
                   override=dict(env, ALONELIFE_LAB_USER='' if phase == 'deny' else user.as_posix(),
                                 ALONELIFE_CHECK_USER=user.as_posix()))
        if {p.name: p.read_bytes() for p in control.iterdir()} != files:
            raise RuntimeError('Synthetic production directory changed')
        print('PASS synthetic production files unchanged')
    else:
        launch()


if __name__ == '__main__':
    main()
