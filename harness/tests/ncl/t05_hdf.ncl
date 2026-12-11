; HDF4 (SD), HDF-EOS2 data via HDF4, HDF-EOS5, and the native HDF5 driver.
; Expects plain.h5 (created by run-tests.sh with h5cc) in the working directory.
load "$NCL_TEST_DIR/assert.ncl"
begin
  ; HDF4
  h4 = addfile(data_path("hdf/avhrr.hdf"), "r")
  v4 = getfilevarnames(h4)
  check(dimsizes(v4) .gt. 0 .and. .not. any(ismissing(v4)), "HDF4 avhrr.hdf: " + dimsizes(v4) + " variables")
  delete(h4)

  ; HDF-EOS2 granule read as plain HDF4 (BuildHDFEOS is off; virtual .hdf suffix)
  he2 = addfile(data_path("hdf/MOD04_L2.A2001066.0000.004.2003078090622.he2") + ".hdf", "r")
  v2 = getfilevarnames(he2)
  check(dimsizes(v2) .gt. 0 .and. .not. any(ismissing(v2)), "HDF-EOS2 granule via HDF4: " + dimsizes(v2) + " variables")
  delete(he2)

  ; HDF-EOS5
  h5e = addfile(data_path("hdf/MLS-Aura_L2GP-IWC_v02-21-c02_2007d210.he5"), "r")
  v5e = getfilevarnames(h5e)
  check(dimsizes(v5e) .gt. 0 .and. .not. any(ismissing(v5e)), "HDF-EOS5 MLS file: " + dimsizes(v5e) + " variables")
  delete(h5e)

  ; Native HDF5 driver on a plain HDF5 file (dataset /z = 1..5)
  check(fileexists("plain.h5"), "plain.h5 fixture present")
  h5 = addfile("plain.h5", "r")
  vh = getfilevarnames(h5)
  check(.not. any(ismissing(vh)), "HDF5 driver lists variables: " + str_join(vh, ","))
  z = h5->z
  check_close(z, (/1., 2., 3., 4., 5./), 0., "HDF5 driver reads /z")

  print("TEST_OK")
end
