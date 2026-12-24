# CurvatureBuilder

Scripts that download OpenStreetMap extracts from Geofabrik and run them
through [Curvature](https://github.com/adamfranco/curvature) to build its
output files.

| Script | What it does |
|---|---|
| `bin/download_next` | Downloads the next place in `$places` (from `config.php`) to `$pbf_dir`, then records it in `data/last_downloaded`. Each run downloads one place, cycling through the list. If a download fails or is interrupted, the next run tries the same place again, unless Geofabrik doesn't have it (404). |
| `bin/download_single <place>` | Downloads one named place from `$places`. |
| `bin/process_newer` | Finds every place whose `.osm.pbf` file is newer than its output and hands them to `process_places`. When none is newer, it does nothing. |
| `bin/process_places <place> [<place> ...]` | Processes the named places from `$places`, whether or not their downloads are newer than their output, writing to `$kml_dir`. It then rebuilds the indices, and optionally loads PostGIS and rsyncs the results. Run it yourself to preview changes to Curvature's processing on particular places without waiting for their next download. |

## Configuration

Copy `config.php.example` to `config.php` and set the paths, the places to
download, and any rsync or PostGIS output options.

`process_places` can load each place into several PostGIS databases: list them
in `$postgis_databases`. If loading into one fails, it still loads the
others, then reports the failure. `process_newer` doesn't process the place
again until its next download, so a database that missed a load stays behind
until then, unless you run `process_places` for the place sooner.
Each load writes the area it changed to
`data/db_updates/postgis_updated--<time>--<place>--<database>.geojson`.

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

`process_places` and `process_newer` write the same intermediate and output
files, so they must share one lock file:

```bash
flock data/process.lock bin/process_places north-america/us/vermont
```

Without `-n`, `flock` waits for a running `process_newer` to finish instead
of giving up.

Use a separate lock file for downloads, so a download and a processing run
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

## Running in Docker

The `Dockerfile` builds one image that runs either script. It includes
[Curvature](https://github.com/adamfranco/curvature) and
[CurvatureSite](https://github.com/adamfranco/CurvatureSite), fetched from
GitHub (`master` by default; set the `CURVATURE_REF` and
`CURVATURESITE_REF` build arguments to change that):

```bash
docker build -t curvature-builder .
```

To build from local checkouts of those repositories instead:

```bash
docker build \
  --build-context curvature=../curvature \
  --build-context curvaturesite=../CurvatureSite \
  -t curvature-builder .
```

The image's own `config.php` ([`docker/config.php`](docker/config.php))
fixes the paths inside the container. Everything else, at least `$places`,
goes in a PHP file mounted at `/etc/curvature/config.php`, which is read
last and can override any setting:

```php
<?php
$places[] = "north-america/us/vermont";
```

Mount these directories:

| Mounted at | Holds |
|---|---|
| `/etc/curvature` (read-only) | `config.php` |
| `/app/CurvatureBuilder/data` | `last_downloaded` and `db_updates/` |
| `/data/pbf` | Downloaded `.osm.pbf` files (`$pbf_dir`) |
| `/data/kml` | Processed output and its index pages (`$kml_dir`) |
| `/data/scratch` | Intermediate files (`$temp_dir`); not worth backing up |

The image runs as UID/GID 1000:1000, so those directories must be writable
by that user. Pass `--user` to run as someone else.

```bash
docker run --rm \
  -v /etc/curvature:/etc/curvature:ro \
  -v /srv/curvature/state:/app/CurvatureBuilder/data \
  -v /srv/curvature/pbf:/data/pbf \
  -v /srv/curvature/output:/data/kml \
  -v /srv/scratch/curvature:/data/scratch \
  curvature-builder download_next
```

Run `process_newer` and `process_places <place>` the same way. They all
exit non-zero when something fails.

To rsync the output over SSH, put the key and a `known_hosts` file in the
mounted `/etc/curvature` and point ssh at them in `$rsync_options`. The
container's user, `curvature` (UID 1000), has no home directory, and ssh
won't use a key that other users can read, so the key must be owned by that
user and have mode 0600. ssh also needs a user entry for the UID it runs as,
so if you pass `--user` to run as another UID, rsync over SSH won't work:

```php
$rsync_target = 'user@www.example.com:/var/www/curvature/';
$rsync_options = '-e "ssh -i /etc/curvature/ssh/id_ed25519'
  .' -o UserKnownHostsFile=/etc/curvature/ssh/known_hosts'
  .' -o StrictHostKeyChecking=yes -o BatchMode=yes"';
```

To stop runs from overlapping, run them from systemd timers, which never
start a service again while it's still running, or wrap `docker run` in
`flock` on the host as described above. Keep `docker run` attached (no
`-d`) so it lasts as long as the container.
