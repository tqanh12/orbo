//! The "Tasks" in the menu of the taskbar button. Each starts Orbo with an orbo:// link; the running window gets it (single instance).
use windows::{core::{Interface, HSTRING}, Win32::{Storage::EnhancedStorage::PKEY_Title, System::Com::{CoCreateInstance, CoInitializeEx, CoUninitialize, StructuredStorage::PROPVARIANT, CLSCTX_INPROC_SERVER, COINIT_APARTMENTTHREADED},
    UI::Shell::{Common::{IObjectArray, IObjectCollection}, DestinationList, EnumerableObjectCollection, ICustomDestinationList, IShellLinkW, PropertiesSystem::IPropertyStore, ShellLink}}};

/// (name, link) of each task. On a thread of its own (COM).
pub fn set(items: &[(String, String)]) -> Result<(), String> {
    let exe = HSTRING::from(std::env::current_exe().map_err(|e| e.to_string())?.as_os_str());
    // SAFETY: plain COM calls; everything is released before CoUninitialize
    unsafe {
        CoInitializeEx(None, COINIT_APARTMENTTHREADED).ok().map_err(|e| e.to_string())?;
        let r = (|| -> windows::core::Result<()> {
            let list: ICustomDestinationList = CoCreateInstance(&DestinationList, None, CLSCTX_INPROC_SERVER)?; let mut slots = 0u32; let _gone: IObjectArray = list.BeginList(&mut slots)?;
            let all: IObjectCollection = CoCreateInstance(&EnumerableObjectCollection, None, CLSCTX_INPROC_SERVER)?;
            for (name, link) in items.iter().filter(|i| i.1.starts_with("orbo://open/") && i.1[12..].chars().all(|c| c.is_ascii_lowercase())) {
                let l: IShellLinkW = CoCreateInstance(&ShellLink, None, CLSCTX_INPROC_SERVER)?; l.SetPath(&exe)?; l.SetArguments(&HSTRING::from(link.as_str()))?; l.SetIconLocation(&exe, 0)?;
                let p: IPropertyStore = l.cast()?; p.SetValue(&PKEY_Title, &PROPVARIANT::from(name.as_str()))?; p.Commit()?; all.AddObject(&l)?;
            }
            list.AddUserTasks(&all.cast::<IObjectArray>()?)?; list.CommitList()
        })();
        CoUninitialize(); r.map_err(|e| e.to_string())
    }
}
