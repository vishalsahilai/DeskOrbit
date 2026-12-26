"""Writes the Finder layout for the disk image. Needs the ds_store and mac_alias packages (development only).

Usage: python dmg_layout.py <mounted volume> <output file>
"""
import os, shutil, sys
from ds_store import DSStore
from mac_alias import Alias

volume, output = sys.argv[1:]
path = os.path.join(volume, ".DS_Store")
alias = Alias.for_file(os.path.join(volume, ".background", "background.tiff"))
with DSStore.open(path, "w+") as store:
    store["."]["vSrn"] = ("long", 1)
    store["."]["bwsp"] = {"ShowStatusBar": False, "ShowToolbar": False, "ShowTabView": False, "ShowPathbar": False, "ShowSidebar": False,
                          "ContainerShowSidebar": False, "PreviewPaneVisibility": False, "WindowBounds": "{{200, 200}, {600, 408}}"}
    store["."]["icvp"] = {"viewOptionsVersion": 1, "backgroundType": 2, "backgroundImageAlias": alias.to_bytes(), "backgroundColorRed": 1.0,
                          "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0, "gridSpacing": 100.0,
                          "arrangeBy": "none", "showIconPreview": True, "showItemInfo": False, "labelOnBottom": True, "textSize": 13.0,
                          "iconSize": 112.0, "scrollPositionX": 0.0, "scrollPositionY": 0.0}
    store["PaneHarbor.app"]["Iloc"] = (160, 180)
    store["Applications"]["Iloc"] = (440, 180)
shutil.copyfile(path, output)
