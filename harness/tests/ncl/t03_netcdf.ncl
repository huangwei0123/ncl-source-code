; NetCDF I/O: classic write/read, NetCDF-4 compressed write/read, shipped sample data.
load "$NCL_TEST_DIR/assert.ncl"
begin
  T = onedtond(fspan(-10., 30., 4*5*6), (/4, 5, 6/))
  T!0 = "time"
  T!1 = "lat"
  T!2 = "lon"
  T@units = "degC"
  T@long_name = "harness temperature"

  ; --- classic ---
  fn = "t03_classic.nc"
  system("rm -f " + fn)
  f = addfile(fn, "c")
  f@title = "ncl harness"
  f->T = T
  delete(f)

  g = addfile(fn, "r")
  check(isfilevar(g, "T"), "classic: variable present")
  check_close(g->T, T, 0., "classic: data round trip")
  check(g@title .eq. "ncl harness", "classic: global attribute")
  check(g->T@units .eq. "degC", "classic: variable attribute")
  kind = systemfunc("ncdump -k " + fn)
  check(kind(0) .eq. "classic", "classic: ncdump -k says classic")
  delete(g)

  ; --- NetCDF-4 (HDF5 backend) with deflate ---
  setfileoption("nc", "Format", "NetCDF4")
  setfileoption("nc", "CompressionLevel", 5)
  fn4 = "t03_nc4.nc"
  system("rm -f " + fn4)
  f4 = addfile(fn4, "c")
  f4->T = T
  delete(f4)
  setfileoption("nc", "Format", "classic")
  setfileoption("nc", "CompressionLevel", -1)

  kind4 = systemfunc("ncdump -k " + fn4)
  check(kind4(0) .eq. "netCDF-4", "nc4: ncdump -k says netCDF-4")
  g4 = addfile(fn4, "r")
  check_close(g4->T, T, 0., "nc4: data round trip")
  delete(g4)

  ; --- shipped sample data ---
  s = addfile(data_path("cdf/sst30e_netcdf.nc"), "r")
  vnames = getfilevarnames(s)
  check(dimsizes(vnames) .gt. 0, "sample file sst30e_netcdf.nc has variables")

  print("TEST_OK")
end
