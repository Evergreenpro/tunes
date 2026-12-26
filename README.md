# OpenMusic

## Easiest: GitHub builds it
Put everything in this folder (including the hidden .github folder) in a new repo:
    git init && git add . && git commit -m tunes
    git branch -M main && git remote add origin <your repo url> && git push -u origin main
Open the repo's Actions tab, wait for "build", download OpenMusic-deb, unzip it.

## Or build on Arch
    sudo pacman -S --needed base-devel git curl perl fakeroot rsync
    sh setup.sh && sh deps.sh
    make package FINALPACKAGE=1 THEOS=$HOME/theos

## Install
Copy the .deb to the iPhone and open it in Filza > Install,
or: scp it over, then `dpkg -i file.deb` as root.

## Screenshots
Add them as Resources/preview1.png to preview6.png.

<img src="Resources/preview1.png" width="200"> <img src="Resources/preview2.png" width="200"> <img src="Resources/preview3.png" width="200"> <img src="Resources/preview4.png" width="200"> <img src="Resources/preview5.png" width="200"> <img src="Resources/preview6.png" width="200"> 
