<?php

// Configuration used inside the Docker image. The paths below are fixed by
// the image; mount host directories over them (see README.md).
//
// Everything else, at least $places, goes in /etc/curvature/config.php,
// which is mounted from the host and read last, so it can override any of
// these settings.

$pbf_dir = '/data/pbf';
$kml_dir = '/data/kml';
$temp_dir = '/data/scratch';
$curvature_path = '/app/curvature/bin';
$curvature_site_tools_path = '/app/CurvatureSite';

$wget = 'wget';
$rsync = 'rsync';
$rsync_options = '';
$rsync_target = '';

$postgis_database = '';
$postgis_host = '';
$postgis_port = 5432;
$postgis_user = '';
$postgis_password = '';
$postgis_databases = [];

$places = [];
$miles_places = [
  'north-america/us',
  'europe/great-britain',
];

$host_config = '/etc/curvature/config.php';
if (file_exists($host_config)) {
  include $host_config;
}
