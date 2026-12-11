; HDF4 (SD), HDF-EOS5 and HDF5 readers.
load "$NCL_TEST_DIR/assert.ncl"
begin
  ; HDF4
  h4 = addfile(data_path("hdf/avhrr.hdf"), "r")
  v4 = getfilevarnames(h4)
  check(dimsizes(v4) .gt. 0, "HDF4 avhrr.hdf: " + dimsizes(v4) + " variables")
  delete(h4)

  ; HDF-EOS5
  h5e = addfile(data_path("hdf/MLS-Aura_L2GP-IWC_v02-21-c02_2007d210.he5"), "r")
  v5e = getfilevarnames(h5e)
  check(dimsizes(v5e) .gt. 0, "HDF-EOS5 MLS file: " + dimsizes(v5e) + " variables")
  delete(h5e)

  ; HDF5: write a NetCDF-4 file, then open it through NCL's native HDF5
  ; driver by appending a virtual ".h5" suffix.
  setfileoption("nc", "Format", "NetCDF4")
  fn = "t05_h5src.nc"
  system("rm -f " + fn)
  f = addfile(fn, "c")
  z = fspan(1., 5., 5)
  z!0 = "n"
  f->z = z
  delete(f)
  setfileoption("nc", "Format", "classic")

  h5 = addfile(fn + ".h5", "r")
  vh = getfilevarnames(h5)
  check(any(vh .eq. "z"), "HDF5 driver sees variable z")
  check_close(h5->z, z, 0., "HDF5 driver reads values")

  print("TEST_OK")
end
