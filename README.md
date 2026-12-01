# CurvatureBuilder

Scripts that download OpenStreetMap extracts from Geofabrik and run them
through [Curvature](https://github.com/adamfranco/curvature) to build its
output files.

| Script | What it does |
|---|---|
| `bin/download_next` | Downloads the next place in `$places` (from `config.php`) to `$pbf_dir`, then records it in `data/last_downloaded`. Each run downloads one place, cycling through the list. |
| `bin/download_single <place>` | Downloads one named place from `$places`. |
| `bin/process_newer` | Processes every place whose `.osm.pbf` file is newer than its output, writing to `$kml_dir`, and optionally rsyncs the results and loads PostGIS. |

## Configuration

Copy `config.php.example` to `config.php` and set the paths, the places to
download, and any rsync or PostGIS output options.

## Preventing overlapping runs

A download or processing run can take hours, and the scripts are usually run
on a schedule. A second copy of the same script must not start while the
first is still running: both would write the same files.

The scripts don't check for this themselves. Run them under
[`flock(1)`](https://man7.org/linux/man-pages/man1/flock.1.html), which
holds a lock on a file for as long as the command runs:

- With `-n`, a second run finds the lock taken and exits straight away
  instead of waiting.
- The kernel releases the lock when the process exits, however it exits,
  including a crash, `kill -9` or a container being killed. A lock file
  left behind is harmless: it's just an empty file that the next run locks.
  There is no stale lock to clean up.

Use a separate lock file for each script, so a download and a processing run
can still overlap with each other. That's safe because downloads are written
to a temporary name and renamed into place when complete.

`flock` is part of util-linux and is installed on most Linux systems. On
macOS it's available from Homebrew (`brew install flock`).

By default `flock -n` exits with status 1 when it skips a run. Add `-E 0`
(`--conflict-exit-code 0`) if your scheduler should treat a skipped run as
a success rather than a failure.

### On a single machine or VM

Point `flock` at a lock file in a directory that every run sees, such as the
`data/` directory:

```bash
flock -n data/download.lock bin/download_next
```

```bash
flock -n data/process.lock bin/process_newer
```

From cron, use absolute paths:

```
*/30 * * * * flock -n /opt/CurvatureBuilder/data/download.lock /opt/CurvatureBuilder/bin/download_next
0    2 * * * flock -n /opt/CurvatureBuilder/data/process.lock  /opt/CurvatureBuilder/bin/process_newer
```

### With `docker run`

These examples assume an image named `curvaturebuilder` with this repository
at `/app`, and these directories on the Docker host:

| Host directory | Mounted at | Holds |
|---|---|---|
| `/srv/curvature/state` | `/app/data` | `last_downloaded`, `db_updates/`, lock files |
| `/srv/curvature/pbf` | `/data/pbf` | Downloaded `.osm.pbf` files (`$pbf_dir`) |
| `/srv/curvature/output` | `/data/output` | Processed output (`$kml_dir`) |
| `/srv/scratch` | `/tmp` | Intermediate files (`$temp_dir`) |
| `/srv/curvature/config.php` | `/app/config.php` | Configuration |

Run containers as the user that owns those directories (for example
`--user 1000:1000`) so the files they write have the right ownership.

There are two ways to apply the lock. Both work across containers on the
same host, because every container shares the host's kernel, which is what
tracks `flock` locks. Don't rely on them between separate VMs or machines
that share a network or virtiofs mount.

#### Option 1: `flock` around `docker run` on the host

The lock is held by the `docker run` command on the host, so the image
doesn't need `flock` installed. The host only needs `flock` itself:

```bash
flock -n /srv/curvature/state/download.lock \
  docker run --rm --user 1000:1000 \
    -v /srv/curvature/state:/app/data \
    -v /srv/curvature/pbf:/data/pbf \
    -v /srv/curvature/config.php:/app/config.php:ro \
    curvaturebuilder bin/download_next
```

```bash
flock -n /srv/curvature/state/process.lock \
  docker run --rm --user 1000:1000 \
    -v /srv/curvature/state:/app/data \
    -v /srv/curvature/pbf:/data/pbf:ro \
    -v /srv/curvature/output:/data/output \
    -v /srv/scratch:/tmp \
    -v /srv/curvature/config.php:/app/config.php:ro \
    curvaturebuilder bin/process_newer
```

Keep `docker run` attached (no `-d`) so it lasts as long as the container.
One caveat: if the `docker run` process itself is killed with `kill -9`,
the lock is released while the container keeps running. Use option 2 if
that matters.

#### Option 2: `flock` inside the container

The lock is held by a process inside the container, so it lasts exactly as
long as the container does. The image needs `flock` installed (`util-linux`
on Debian and Ubuntu; Alpine's BusyBox already includes a `flock` that
supports `-n` but not `-E`), and the lock
file must be on a mounted volume so other containers see it:

```bash
docker run --rm --user 1000:1000 \
  -v /srv/curvature/state:/app/data \
  -v /srv/curvature/pbf:/data/pbf \
  -v /srv/curvature/config.php:/app/config.php:ro \
  curvaturebuilder flock -n /app/data/download.lock bin/download_next
```

```bash
docker run --rm --user 1000:1000 \
  -v /srv/curvature/state:/app/data \
  -v /srv/curvature/pbf:/data/pbf:ro \
  -v /srv/curvature/output:/data/output \
  -v /srv/scratch:/tmp \
  -v /srv/curvature/config.php:/app/config.php:ro \
  curvaturebuilder flock -n /app/data/process.lock bin/process_newer
```

A container that finds the lock taken exits straight away, and `--rm`
removes it.
