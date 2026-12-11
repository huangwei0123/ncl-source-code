; Shapefile reader (GDAL/OGR) + polygon helper.
load "$NCL_TEST_DIR/assert.ncl"
begin
  f = addfile(data_path("shp/states.shp"), "r")
  vn = getfilevarnames(f)
  check(any(vn .eq. "geometry") .and. any(vn .eq. "segments"), "states.shp: geometry/segments present")
  check(any(vn .eq. "x") .and. any(vn .eq. "y"), "states.shp: x/y present")
  nfeat = dimsizes(f->geometry(:, 0))
  check(nfeat .ge. 48, "states.shp: " + nfeat + " features")
  lon = f->x
  check(min(lon) .lt. -120 .and. max(lon) .gt. -70, "states.shp: longitudes span CONUS")
  print("TEST_OK")
end
