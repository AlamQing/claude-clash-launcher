#[tauri::command]
#[specta::specta]
pub async fn launch_claude() -> Result<(), String> {
    #[cfg(target_os = "macos")]
    return macos::launch().await.map_err(str::to_owned);

    #[cfg(not(target_os = "macos"))]
    Err("unsupportedPlatform".into())
}

#[cfg(target_os = "macos")]
mod macos {
    use std::{
        fs::{self, DirBuilder, OpenOptions},
        io::Write as _,
        net::Ipv4Addr,
        os::unix::fs::{DirBuilderExt as _, OpenOptionsExt as _},
        path::Path,
        process::Command,
    };

    use network_interface::{Addr, NetworkInterface, NetworkInterfaceConfig as _};
    use serde_yaml_ng::Value;

    use crate::{
        config::Config,
        core::{manager::RunningMode, runstate::RUN_STATE},
    };

    const CHECK: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/claude-check"));
    const CLAUDE: &str = "/Applications/.Claude-original.noindex/Claude.app";
    static LAUNCH_LOCK: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

    async fn active_tunnel() -> Result<(String, Ipv4Addr), &'static str> {
        let state = RUN_STATE.state();
        if state.mode == RunningMode::NotRunning || !state.tun_capable() || state.op_in_flight {
            return Err("tunInactive");
        }

        let runtime = Config::runtime().await.latest_arc();
        let tun = runtime
            .config
            .as_ref()
            .and_then(|config| config.get("tun"))
            .ok_or("tunInactive")?;
        if tun.get("enable").and_then(Value::as_bool) != Some(true) {
            return Err("tunInactive");
        }

        let device = tun.get("device").and_then(Value::as_str).ok_or("tunInactive")?;
        let interfaces = NetworkInterface::show().map_err(|_| "tunInactive")?;
        let interface = interfaces
            .into_iter()
            .find(|interface| interface.name == device)
            .ok_or("tunInactive")?;
        let address = interface.addr.into_iter().find_map(|addr| match addr {
            Addr::V4(addr) => Some(addr.ip),
            Addr::V6(_) => None,
        });
        Ok((device.to_owned(), address.ok_or("tunInactive")?))
    }

    fn check_egress() -> Result<(), &'static str> {
        let directory = std::env::temp_dir().join(format!("clash-verge-claude-{}", nanoid::nanoid!()));
        DirBuilder::new()
            .mode(0o700)
            .create(&directory)
            .map_err(|_| "checkFailed")?;
        let executable = directory.join("claude-check");
        let output = (|| {
            let mut file = OpenOptions::new()
                .create_new(true)
                .write(true)
                .mode(0o700)
                .open(&executable)?;
            file.write_all(CHECK)?;
            drop(file);
            Command::new(&executable).output()
        })();
        let _ = fs::remove_dir_all(&directory);
        let output = output.map_err(|_| "checkFailed")?;

        if output.status.success() {
            return Ok(());
        }

        Err(match String::from_utf8_lossy(&output.stdout).trim() {
            "missingIp" => "missingIp",
            "ipMismatch" => "ipMismatch",
            "unsupportedRegion" => "unsupportedRegion",
            "dnsFailed" => "dnsFailed",
            "udpFailed" => "udpFailed",
            "pageUnavailable" => "pageUnavailable",
            "timeout" => "timeout",
            _ => "checkFailed",
        })
    }

    pub(super) async fn launch() -> Result<(), &'static str> {
        let _guard = LAUNCH_LOCK.try_lock().map_err(|_| "checkInProgress")?;
        if !Path::new(CLAUDE).join("Contents/MacOS/Claude").is_file() {
            return Err("claudeMissing");
        }
        let tunnel = active_tunnel().await?;
        tokio::task::spawn_blocking(check_egress)
            .await
            .map_err(|_| "checkFailed")??;
        if active_tunnel().await? != tunnel {
            return Err("tunInactive");
        }

        let status = Command::new("/usr/bin/open")
            .arg(CLAUDE)
            .status()
            .map_err(|_| "launchFailed")?;
        status.success().then_some(()).ok_or("launchFailed")
    }
}
