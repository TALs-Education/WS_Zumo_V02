# Making and applying a ZumoPi V02 SD-card image

One reference robot is set up and tested (`setup_zumo.sh`, example tests, motor test).
Its SD card is then copied to the other robots as an **image**. All robots keep the
hostname `pi` and user `pi`. Each flashed card gets its own SSH keys and machine-id
on its first boot.

## What you need

- the reference robot, powered and on the network (`ssh zumo`)
- a USB stick, 16 GB or more per image, formatted **exFAT** (see below)
- a Windows PC with [Raspberry Pi Imager](https://www.raspberrypi.com/software/)
- SD cards of **16 GB or more** for the robots

## 1. Prepare the reference robot

On the robot (SSH or terminal), as user `pi`:

```bash
bash ~/WS_Zumo_V02/imaging/prepare_image.sh
```

Type `PREPARE` when asked. It:
- updates `~/WS_Zumo_V02` from GitHub
- resets `~/WS_Zumo`, the aliases, the auto-shutdown and the network guard to the GitHub default (user files in `~/WS_Zumo` are erased)
- removes test files, logs, caches and history

It does not change the robot's own identity.

## 2. Make the image

Plug the USB stick into the robot. On the desktop it is mounted under
`/media/pi/<name>`. Without a desktop, mount it:
`sudo mkdir -p /media/pi/usb && sudo mount /dev/sda1 /media/pi/usb`.

```bash
sudo bash ~/WS_Zumo_V02/imaging/make_image.sh /media/pi/<name>/zumopi_YYYYMMDD.img
```

- **Time:** about 10 minutes.
- **Result:** `zumopi_YYYYMMDD.img`, about 9–10 GB. Copy it to the backup hard disk as well.
- **The reference robot keeps working as before.** All clone changes are made inside the image file.
- **Optional:** add `--xz` to also write a compressed `.img.xz` (about 3 GB, 10–20 minutes more),
  for when space is short. Raspberry Pi Imager flashes either one.

Then unmount the stick before pulling it out: `sudo umount /media/pi/<name>`, or eject it on the desktop.

## Several images on one stick

**Yes.** Images are ordinary files, so one stick can hold several, for example one per
semester or OS version. Name them by date. A 64 GB stick holds about **5 images** of
about 10 GB each. Keep a copy of each on the backup hard disk.

Format the stick as **exFAT**: in Windows, right-click the drive, then Format, then exFAT.
exFAT works on Windows and on the Pi, and holds files over 4 GB. FAT32 cannot hold a
`.img` over 4 GB.

## 3. Apply an image on Windows

1. Copy the `.img` from the stick (or the backup disk) to the PC. Flashing straight from the stick also works, but it is slower.
2. Put a new SD card (16 GB or more) in the PC's card reader.
3. Open **Raspberry Pi Imager**:
   - **Device:** Raspberry Pi 5
   - **Operating System:** scroll down, then **Use custom**, then choose the `.img`
   - **Storage:** the SD card. Check the size, so you don't pick the wrong drive.
4. When Imager asks about **OS customisation, choose NO**. The image already has the
   user, Wi-Fi, SSH and settings. Customisation would not apply anyway, because cloud-init is off in the image.
5. **Write**. Imager writes and verifies the card, which takes 5–10 minutes.

[balenaEtcher](https://etcher.balena.io/) also works: Flash from file, Select target, Flash.
Windows may then say the card "needs to be formatted". Click **Cancel**: Windows cannot
read the Linux partition. Nothing is wrong with the card.

## 4. First boot of a flashed card

Put the card in a robot and power it on. On the first boot `zumo-firstboot`:
- grows the root partition to the full card
- makes new SSH host keys and a new machine-id
- **reboots once**, after about 1 minute. Then the robot is ready.

Its log is `/var/log/zumo-firstboot.log`.

- **Network:** the robot connects to `Controllab` / `Controllab_223` on wlan0.
  Its IP comes from the router (DHCP, by the robot's own MAC address).
- **SSH from the PC:** the new host key means the PC warns at the first `ssh`.
  Remove the old entry with `ssh-keygen -R <ip>`, then connect again.
- **Zumo firmware:** flash the current Teleoperate on each robot's Zumo once.
  The GUI shows "Motion: unknown" until this is done.

  ```bash
  zumoCompile ~/WS_Zumo/Arduino/Examples/Teleoperate && zumoUpload ~/WS_Zumo/Arduino/Examples/Teleoperate
  ```

## 5. Check a new robot

```bash
df -h /                                   # size close to the card size
cat /var/log/zumo-firstboot.log           # grown, new keys, new machine-id
systemctl is-enabled autoshutdown.timer zumo-netguard.timer
python3 ~/WS_Zumo/Python/Examples/zumo_battery.py   # Ctrl+C to stop
```

## Rebuilding without an image

Flash plain Raspberry Pi OS (64-bit, Trixie) and run `setup_zumo.sh` (see the README).
It takes about 40 minutes and needs internet. `python_env/requirements_trixie.lock`
keeps the Python packages at the tested versions.
