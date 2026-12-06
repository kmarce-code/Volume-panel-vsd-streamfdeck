$ErrorActionPreference = 'Stop'

# Audio helper for the Volume Panel plugin (v1.1).
# Reads one command per line on stdin, writes one reply per line on stdout.
# Line format in : id<TAB>command<TAB>arg1<TAB>arg2<TAB>arg3
# Line format out: id<TAB>OK<TAB>{json}   or   id<TAB>ERR<TAB>message
# Written for Windows PowerShell 5.1 (C# 5), which ships with Windows 10 and 11.

$src = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace VP
{
    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceEnumerator
    {
        void EnumAudioEndpoints(int dataFlow, int stateMask, out IMMDeviceCollection devices);
        void GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice device);
        void GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IMMDevice device);
        void RegisterEndpointNotificationCallback(IntPtr client);
        void UnregisterEndpointNotificationCallback(IntPtr client);
    }

    [ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceCollection
    {
        void GetCount(out uint count);
        void Item(uint index, out IMMDevice device);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDevice
    {
        void Activate(ref Guid iid, int clsCtx, IntPtr activationParams, [MarshalAs(UnmanagedType.IUnknown)] out object iface);
        void OpenPropertyStore(int access, out IPropertyStore store);
        void GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
        void GetState(out int state);
    }

    [StructLayout(LayoutKind.Sequential)]
    struct PropertyKey
    {
        public Guid fmtid;
        public uint pid;
    }

    [StructLayout(LayoutKind.Explicit, Size = 24)]
    struct PropVariant
    {
        [FieldOffset(0)] public ushort vt;
        [FieldOffset(8)] public IntPtr ptr;
    }

    [ComImport, Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPropertyStore
    {
        void GetCount(out uint count);
        void GetAt(uint index, out PropertyKey key);
        void GetValue(ref PropertyKey key, out PropVariant value);
        void SetValue(ref PropertyKey key, ref PropVariant value);
        void Commit();
    }

    [ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioSessionManager2
    {
        void GetAudioSessionControl(IntPtr sessionGuid, int streamFlags, out IAudioSessionControl control);
        void GetSimpleAudioVolume(IntPtr sessionGuid, int streamFlags, out ISimpleAudioVolume volume);
        void GetSessionEnumerator(out IAudioSessionEnumerator enumerator);
        void RegisterSessionNotification(IntPtr notification);
        void UnregisterSessionNotification(IntPtr notification);
        void RegisterDuckNotification([MarshalAs(UnmanagedType.LPWStr)] string sessionId, IntPtr duck);
        void UnregisterDuckNotification(IntPtr duck);
    }

    [ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioSessionEnumerator
    {
        void GetCount(out int count);
        void GetSession(int index, out IAudioSessionControl control);
    }

    [ComImport, Guid("F4B1A599-7266-4319-A8CA-E70ACB11E8CD"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioSessionControl
    {
        void GetState(out int state);
        void GetDisplayName([MarshalAs(UnmanagedType.LPWStr)] out string name);
        void SetDisplayName([MarshalAs(UnmanagedType.LPWStr)] string name, ref Guid context);
        void GetIconPath([MarshalAs(UnmanagedType.LPWStr)] out string path);
        void SetIconPath([MarshalAs(UnmanagedType.LPWStr)] string path, ref Guid context);
        void GetGroupingParam(out Guid param);
        void SetGroupingParam(ref Guid param, ref Guid context);
        void RegisterAudioSessionNotification(IntPtr events);
        void UnregisterAudioSessionNotification(IntPtr events);
    }

    [ComImport, Guid("bfb7ff88-7239-4fc9-8fa2-07c950be9c6d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioSessionControl2
    {
        void GetState(out int state);
        void GetDisplayName([MarshalAs(UnmanagedType.LPWStr)] out string name);
        void SetDisplayName([MarshalAs(UnmanagedType.LPWStr)] string name, ref Guid context);
        void GetIconPath([MarshalAs(UnmanagedType.LPWStr)] out string path);
        void SetIconPath([MarshalAs(UnmanagedType.LPWStr)] string path, ref Guid context);
        void GetGroupingParam(out Guid param);
        void SetGroupingParam(ref Guid param, ref Guid context);
        void RegisterAudioSessionNotification(IntPtr events);
        void UnregisterAudioSessionNotification(IntPtr events);
        void GetSessionIdentifier([MarshalAs(UnmanagedType.LPWStr)] out string id);
        void GetSessionInstanceIdentifier([MarshalAs(UnmanagedType.LPWStr)] out string id);
        void GetProcessId(out uint pid);
        [PreserveSig] int IsSystemSoundsSession();
        void SetDuckingPreference([MarshalAs(UnmanagedType.Bool)] bool optOut);
    }

    [ComImport, Guid("87CE5498-68D6-44E5-9215-6DA47EF883D8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ISimpleAudioVolume
    {
        void SetMasterVolume(float level, ref Guid context);
        void GetMasterVolume(out float level);
        void SetMute([MarshalAs(UnmanagedType.Bool)] bool mute, ref Guid context);
        void GetMute([MarshalAs(UnmanagedType.Bool)] out bool mute);
    }

    [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioEndpointVolume
    {
        void RegisterControlChangeNotify(IntPtr notify);
        void UnregisterControlChangeNotify(IntPtr notify);
        void GetChannelCount(out uint count);
        void SetMasterVolumeLevel(float db, ref Guid context);
        void SetMasterVolumeLevelScalar(float level, ref Guid context);
        void GetMasterVolumeLevel(out float db);
        void GetMasterVolumeLevelScalar(out float level);
        void SetChannelVolumeLevel(uint channel, float db, ref Guid context);
        void SetChannelVolumeLevelScalar(uint channel, float level, ref Guid context);
        void GetChannelVolumeLevel(uint channel, out float db);
        void GetChannelVolumeLevelScalar(uint channel, out float level);
        void SetMute([MarshalAs(UnmanagedType.Bool)] bool mute, ref Guid context);
        void GetMute([MarshalAs(UnmanagedType.Bool)] out bool mute);
    }

    [ComImport, Guid("F8679F50-850A-41CF-9C72-430F290290C8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPolicyConfig
    {
        [PreserveSig] int GetMixFormat([MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr format);
        [PreserveSig] int GetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string name, int def, IntPtr format);
        [PreserveSig] int ResetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string name);
        [PreserveSig] int SetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr endpointFormat, IntPtr mixFormat);
        [PreserveSig] int GetProcessingPeriod([MarshalAs(UnmanagedType.LPWStr)] string name, int def, IntPtr defaultPeriod, IntPtr minimumPeriod);
        [PreserveSig] int SetProcessingPeriod([MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr period);
        [PreserveSig] int GetShareMode([MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr mode);
        [PreserveSig] int SetShareMode([MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr mode);
        [PreserveSig] int GetPropertyValue([MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr key, IntPtr value);
        [PreserveSig] int SetPropertyValue([MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr key, IntPtr value);
        [PreserveSig] int SetDefaultEndpoint([MarshalAs(UnmanagedType.LPWStr)] string deviceId, int role);
        [PreserveSig] int SetEndpointVisibility([MarshalAs(UnmanagedType.LPWStr)] string name, int visible);
    }

    class Sess
    {
        public string name;
        public string id;
        public uint pid;
        public ISimpleAudioVolume vol;
    }

    class Fg
    {
        public uint primary;
        public string name = "";
        public List<uint> pids = new List<uint>();
        public List<string> names = new List<string>();
        public List<string> pfns = new List<string>();
    }

    public static class Audio
    {
        [DllImport("ole32.dll")] static extern int PropVariantClear(ref PropVariant pv);
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
        delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
        [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr hWnd, EnumProc proc, IntPtr lParam);
        [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern uint PrivateExtractIcons(string file, int index, int cx, int cy, IntPtr[] phicon, uint[] piconid, uint nIcons, uint flags);
        [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr h);
        [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
        [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool QueryFullProcessImageName(IntPtr h, int flags, StringBuilder sb, ref int size);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern int GetPackageFamilyName(IntPtr h, ref int len, StringBuilder sb);

        static Guid IID_ASM2 = new Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F");
        static Guid IID_EPV = new Guid("5CDF2C82-841E-4546-9722-0CF74078229A");
        const int CLSCTX_ALL = 23;
        static Dictionary<string, string> friendlyCache = new Dictionary<string, string>();

        static IMMDeviceEnumerator Enumerator()
        {
            Type t = Type.GetTypeFromCLSID(new Guid("BCDE0395-E52F-467C-8E3D-C4579291692E"));
            return (IMMDeviceEnumerator)Activator.CreateInstance(t);
        }

        static string Norm(string s)
        {
            if (s == null) return "";
            s = s.Trim().ToLowerInvariant();
            if (s.EndsWith(".exe")) s = s.Substring(0, s.Length - 4);
            return s;
        }

        static string ProcPath(uint pid)
        {
            if (pid == 0) return "";
            IntPtr h = OpenProcess(0x1000, false, pid);
            if (h == IntPtr.Zero) return "";
            try
            {
                StringBuilder sb = new StringBuilder(1024);
                int size = sb.Capacity;
                if (QueryFullProcessImageName(h, 0, sb, ref size)) return sb.ToString();
                return "";
            }
            finally { CloseHandle(h); }
        }

        static string PackageFamily(uint pid)
        {
            if (pid == 0) return "";
            IntPtr h = OpenProcess(0x1000, false, pid);
            if (h == IntPtr.Zero) return "";
            try
            {
                StringBuilder sb = new StringBuilder(256);
                int len = sb.Capacity;
                int rc = GetPackageFamilyName(h, ref len, sb);
                return rc == 0 ? sb.ToString() : "";
            }
            catch { return ""; }
            finally { CloseHandle(h); }
        }

        static string ProcName(uint pid)
        {
            if (pid == 0) return "system sounds";
            try { return Process.GetProcessById((int)pid).ProcessName.ToLowerInvariant(); }
            catch { }
            string p = ProcPath(pid);
            if (p.Length > 0) return Norm(Path.GetFileName(p));
            return "";
        }

        static string Friendly(uint pid)
        {
            string path = ProcPath(pid);
            if (path.Length == 0) return ProcName(pid);
            string cached;
            if (friendlyCache.TryGetValue(path, out cached)) return cached;
            string result = "";
            try { result = (FileVersionInfo.GetVersionInfo(path).FileDescription ?? "").Trim(); } catch { }
            if (result.Length == 0) result = Path.GetFileNameWithoutExtension(path);
            friendlyCache[path] = result;
            return result;
        }

        static string Esc(string s)
        {
            if (s == null) return "";
            StringBuilder sb = new StringBuilder();
            foreach (char c in s)
            {
                if (c == '\\') sb.Append("\\\\");
                else if (c == '"') sb.Append("\\\"");
                else if (c < 32) sb.Append(' ');
                else sb.Append(c);
            }
            return sb.ToString();
        }

        static string Num(double d)
        {
            return Math.Round(d, 1).ToString("0.0", CultureInfo.InvariantCulture);
        }

        static string FriendlyName(IMMDevice dev)
        {
            try
            {
                IPropertyStore ps;
                dev.OpenPropertyStore(0, out ps);
                PropertyKey key = new PropertyKey();
                key.fmtid = new Guid("a45c254e-df1c-4efd-8020-67d146a850e0");
                key.pid = 14;
                PropVariant pv;
                ps.GetValue(ref key, out pv);
                string s = null;
                if (pv.vt == 31) s = Marshal.PtrToStringUni(pv.ptr);
                PropVariantClear(ref pv);
                return s == null ? "" : s;
            }
            catch { return ""; }
        }

        static string DefaultDeviceId(int role)
        {
            IMMDevice d;
            Enumerator().GetDefaultAudioEndpoint(0, role, out d);
            string id;
            d.GetId(out id);
            return id;
        }

        static List<Sess> Sessions()
        {
            List<Sess> list = new List<Sess>();
            IMMDeviceEnumerator en = Enumerator();
            IMMDeviceCollection col;
            en.EnumAudioEndpoints(0, 1, out col);
            uint n;
            col.GetCount(out n);
            for (uint i = 0; i < n; i++)
            {
                try
                {
                    IMMDevice dev;
                    col.Item(i, out dev);
                    Guid iid = IID_ASM2;
                    object o;
                    dev.Activate(ref iid, CLSCTX_ALL, IntPtr.Zero, out o);
                    IAudioSessionManager2 mgr = (IAudioSessionManager2)o;
                    IAudioSessionEnumerator se;
                    mgr.GetSessionEnumerator(out se);
                    int cnt;
                    se.GetCount(out cnt);
                    for (int j = 0; j < cnt; j++)
                    {
                        try
                        {
                            IAudioSessionControl c;
                            se.GetSession(j, out c);
                            int state;
                            c.GetState(out state);
                            if (state == 2) continue; // expired
                            IAudioSessionControl2 c2 = (IAudioSessionControl2)c;
                            uint pid;
                            c2.GetProcessId(out pid);
                            Sess s = new Sess();
                            s.pid = pid;
                            s.name = ProcName(pid);
                            string sid = "";
                            try { c2.GetSessionIdentifier(out sid); } catch { }
                            s.id = sid == null ? "" : sid;
                            s.vol = (ISimpleAudioVolume)c;
                            list.Add(s);
                        }
                        catch { }
                    }
                }
                catch { }
            }
            return list;
        }

        static void AddFg(Fg f, uint pid)
        {
            if (pid == 0 || f.pids.Contains(pid)) return;
            f.pids.Add(pid);
            string n = ProcName(pid);
            if (n.Length > 0 && n != "applicationframehost" && !f.names.Contains(n)) f.names.Add(n);
            string pfn = PackageFamily(pid);
            if (pfn.Length > 0 && !f.pfns.Contains(pfn)) f.pfns.Add(pfn);
        }

        // The app the user is looking at. For Store (UWP) apps the visible window belongs to
        // ApplicationFrameHost, so the real app processes are found among its child windows.
        static Fg Foreground()
        {
            Fg f = new Fg();
            IntPtr h = GetForegroundWindow();
            if (h == IntPtr.Zero) return f;
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            f.primary = pid;
            string n = ProcName(pid);
            if (n == "applicationframehost")
            {
                uint host = pid;
                List<uint> kids = new List<uint>();
                EnumProc cb = delegate (IntPtr child, IntPtr lp)
                {
                    uint cp;
                    GetWindowThreadProcessId(child, out cp);
                    if (cp != 0 && cp != host && !kids.Contains(cp)) kids.Add(cp);
                    return true;
                };
                EnumChildWindows(h, cb, IntPtr.Zero);
                foreach (uint k in kids) AddFg(f, k);
                if (kids.Count > 0) f.primary = kids[0];
                else AddFg(f, pid);
            }
            else AddFg(f, pid);
            f.name = ProcName(f.primary);
            return f;
        }

        static bool MatchesFocus(Sess s, Fg f)
        {
            if (f.pids.Contains(s.pid)) return true;
            if (s.name.Length > 0 && f.names.Contains(s.name)) return true;
            if (s.id.Length > 0)
                foreach (string pfn in f.pfns)
                    if (s.id.IndexOf(pfn, StringComparison.OrdinalIgnoreCase) >= 0) return true;
            return false;
        }

        // ---- volume / mute for an app (or the focused app) ----
        static string AppState(string kind, string name, bool setVol, double vol, bool toggleMute)
        {
            Fg fg = null;
            string target = "";
            if (kind == "focus") { fg = Foreground(); target = fg.name; }
            else target = Norm(name);
            List<Sess> hit = new List<Sess>();
            List<Sess> all = Sessions();
            foreach (Sess s in all)
            {
                if (kind == "focus" ? MatchesFocus(s, fg) : s.name == target) hit.Add(s);
            }
            if (hit.Count == 0 && kind == "app" && target.Length >= 3)
            {
                // Looser fallback: names that contain each other (discord / discordptb), or the app's display name.
                foreach (Sess s in all)
                {
                    if (s.name.Length < 3) continue;
                    if (s.name.Contains(target) || target.Contains(s.name) ||
                        Friendly(s.pid).ToLowerInvariant() == target) hit.Add(s);
                }
            }
            if (hit.Count == 0)
            {
                string lab = kind == "focus" ? Friendly(fg.primary) : target;
                return "{\"found\":false,\"name\":\"" + Esc(target) + "\",\"label\":\"" + Esc(lab) + "\",\"vol\":0.0,\"mute\":false}";
            }
            Guid ctx = Guid.Empty;
            if (setVol)
            {
                float f = (float)Math.Max(0.0, Math.Min(1.0, vol / 100.0));
                foreach (Sess s in hit) { try { s.vol.SetMasterVolume(f, ref ctx); } catch { } }
            }
            if (toggleMute)
            {
                bool cur = false;
                try { hit[0].vol.GetMute(out cur); } catch { }
                foreach (Sess s in hit) { try { s.vol.SetMute(!cur, ref ctx); } catch { } }
            }
            float v = 0f;
            bool m = false;
            try { hit[0].vol.GetMasterVolume(out v); } catch { }
            try { hit[0].vol.GetMute(out m); } catch { }
            string shown = kind == "focus" ? hit[0].name : target;
            string label = kind == "focus" ? Friendly(fg.primary) : Friendly(hit[0].pid);
            if (label.Length == 0) label = shown;
            return "{\"found\":true,\"name\":\"" + Esc(shown) + "\",\"label\":\"" + Esc(label) + "\",\"vol\":" + Num(v * 100.0) + ",\"mute\":" + (m ? "true" : "false") + "}";
        }

        // EndpointFormFactor of a device: 1 speakers, 3 headphones, 5 headset, 9 HDMI/display ... (-1 = unknown)
        static int FormFactor(IMMDevice dev)
        {
            try
            {
                IPropertyStore ps;
                dev.OpenPropertyStore(0, out ps);
                PropertyKey key = new PropertyKey();
                key.fmtid = new Guid("1da5d803-d492-4edd-8c23-e0c0ffee7f0e");
                key.pid = 0;
                PropVariant pv;
                ps.GetValue(ref key, out pv);
                int r = -1;
                if (pv.vt == 19) r = (int)(pv.ptr.ToInt64() & 0xFFFFFFFF);
                PropVariantClear(ref pv);
                return r;
            }
            catch { return -1; }
        }

        // ---- default playback device (flow 0) or default microphone (flow 1) ----
        static string EndpointState(int flow, bool setVol, double vol, bool toggleMute)
        {
            IMMDevice dev;
            Enumerator().GetDefaultAudioEndpoint(flow, 1, out dev);
            Guid iid = IID_EPV;
            object o;
            dev.Activate(ref iid, CLSCTX_ALL, IntPtr.Zero, out o);
            IAudioEndpointVolume ev = (IAudioEndpointVolume)o;
            Guid ctx = Guid.Empty;
            if (setVol)
            {
                float f = (float)Math.Max(0.0, Math.Min(1.0, vol / 100.0));
                ev.SetMasterVolumeLevelScalar(f, ref ctx);
            }
            if (toggleMute)
            {
                bool cur;
                ev.GetMute(out cur);
                ev.SetMute(!cur, ref ctx);
            }
            float v;
            bool m;
            ev.GetMasterVolumeLevelScalar(out v);
            ev.GetMute(out m);
            string nm = flow == 0 ? "master" : "mic";
            string label = flow == 0 ? "Master" : "Mic";
            return "{\"found\":true,\"name\":\"" + nm + "\",\"label\":\"" + label + "\",\"vol\":" + Num(v * 100.0) + ",\"mute\":" + (m ? "true" : "false") + ",\"form\":" + FormFactor(dev) + ",\"dev\":\"" + Esc(flow == 0 ? FriendlyName(dev) : "") + "\"}";
        }

        static string Target(string kind, string name, bool setVol, double vol, bool toggleMute)
        {
            if (kind == "master") return EndpointState(0, setVol, vol, toggleMute);
            if (kind == "mic") return EndpointState(1, setVol, vol, toggleMute);
            if (kind == "focus" || kind == "app") return AppState(kind, name, setVol, vol, toggleMute);
            throw new Exception("unknown target kind: " + kind);
        }

        static string Devices()
        {
            IMMDeviceEnumerator en = Enumerator();
            IMMDeviceCollection col;
            en.EnumAudioEndpoints(0, 1, out col);
            uint n;
            col.GetCount(out n);
            string defId = "";
            try { defId = DefaultDeviceId(1); } catch { }
            StringBuilder sb = new StringBuilder("{\"devices\":[");
            for (uint i = 0; i < n; i++)
            {
                IMMDevice d;
                col.Item(i, out d);
                string id;
                d.GetId(out id);
                if (i > 0) sb.Append(",");
                sb.Append("{\"id\":\"" + Esc(id) + "\",\"name\":\"" + Esc(FriendlyName(d)) + "\",\"default\":" + (id == defId ? "true" : "false") + "}");
            }
            sb.Append("]}");
            return sb.ToString();
        }

        static string Apps()
        {
            List<string> names = new List<string>();
            foreach (Sess s in Sessions())
                if (s.name.Length > 0 && s.name != "system sounds" && !names.Contains(s.name)) names.Add(s.name);
            names.Sort();
            StringBuilder sb = new StringBuilder("{\"apps\":[");
            for (int i = 0; i < names.Count; i++)
            {
                if (i > 0) sb.Append(",");
                sb.Append("\"" + Esc(names[i]) + ".exe\"");
            }
            sb.Append("]}");
            return sb.ToString();
        }

        // Troubleshooting: what the helper sees in the foreground and which audio sessions exist.
        static string Diag()
        {
            Fg fg = Foreground();
            StringBuilder sb = new StringBuilder("{\"fgName\":\"" + Esc(fg.name) + "\",\"fgPrimary\":" + fg.primary + ",\"fgPids\":[");
            for (int i = 0; i < fg.pids.Count; i++) { if (i > 0) sb.Append(","); sb.Append(fg.pids[i]); }
            sb.Append("],\"fgNames\":[");
            for (int i = 0; i < fg.names.Count; i++) { if (i > 0) sb.Append(","); sb.Append("\"" + Esc(fg.names[i]) + "\""); }
            sb.Append("],\"fgPackages\":[");
            for (int i = 0; i < fg.pfns.Count; i++) { if (i > 0) sb.Append(","); sb.Append("\"" + Esc(fg.pfns[i]) + "\""); }
            sb.Append("],\"sessions\":[");
            List<Sess> all = Sessions();
            for (int i = 0; i < all.Count && i < 40; i++)
            {
                if (i > 0) sb.Append(",");
                string id = all[i].id;
                if (id.Length > 160) id = id.Substring(0, 160);
                sb.Append("{\"name\":\"" + Esc(all[i].name) + "\",\"pid\":" + all[i].pid + ",\"id\":\"" + Esc(id) + "\"}");
            }
            sb.Append("]}");
            return sb.ToString();
        }

        static string ToggleDevice(string a, string b)
        {
            if (a.Length == 0 || b.Length == 0) throw new Exception("two devices must be chosen");
            string cur = DefaultDeviceId(0);
            string target = (cur == a) ? b : a;
            IPolicyConfig pc = (IPolicyConfig)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("870af99c-171d-4f9e-af0d-e63df40c2bc9")));
            for (int role = 0; role < 3; role++)
            {
                int hr = pc.SetDefaultEndpoint(target, role);
                if (hr != 0) throw new Exception("SetDefaultEndpoint failed, HRESULT 0x" + hr.ToString("X8"));
            }
            IMMDevice d;
            Enumerator().GetDevice(target, out d);
            return "{\"id\":\"" + Esc(target) + "\",\"name\":\"" + Esc(FriendlyName(d)) + "\"}";
        }

        // ---- keyboard ----
        static bool IsExtended(int vk)
        {
            return (vk >= 0x21 && vk <= 0x28) || vk == 0x2D || vk == 0x2E || vk == 0x5B || (vk >= 0xAD && vk <= 0xB3);
        }

        static void KeyEvent(int vk, bool up)
        {
            uint flags = (IsExtended(vk) ? 1u : 0u) | (up ? 2u : 0u);
            keybd_event((byte)vk, 0, flags, UIntPtr.Zero);
        }

        static void Tap(int vk)
        {
            KeyEvent(vk, false);
            KeyEvent(vk, true);
        }

        static string Media(string what)
        {
            switch (what)
            {
                case "playpause": Tap(0xB3); break;
                case "next": Tap(0xB0); break;
                case "prev": Tap(0xB1); break;
                case "stop": Tap(0xB2); break;
                default: throw new Exception("unknown media key: " + what);
            }
            return "{}";
        }

        static int VkOf(string k)
        {
            if (k.Length == 1)
            {
                char c = k[0];
                if (c >= 'a' && c <= 'z') return 0x41 + (c - 'a');
                if (c >= '0' && c <= '9') return 0x30 + (c - '0');
            }
            if (k.Length >= 2 && k[0] == 'f')
            {
                int n;
                if (int.TryParse(k.Substring(1), out n) && n >= 1 && n <= 24) return 0x6F + n;
            }
            switch (k)
            {
                case "enter": case "return": return 0x0D;
                case "esc": case "escape": return 0x1B;
                case "tab": return 0x09;
                case "space": return 0x20;
                case "backspace": return 0x08;
                case "delete": case "del": return 0x2E;
                case "insert": case "ins": return 0x2D;
                case "home": return 0x24;
                case "end": return 0x23;
                case "pageup": case "pgup": return 0x21;
                case "pagedown": case "pgdn": return 0x22;
                case "up": return 0x26;
                case "down": return 0x28;
                case "left": return 0x25;
                case "right": return 0x27;
                case "printscreen": case "prtsc": return 0x2C;
                case "pause": return 0x13;
                case "capslock": return 0x14;
                case "numlock": return 0x90;
                case "scrolllock": return 0x91;
                case "volumeup": return 0xAF;
                case "volumedown": return 0xAE;
                case "volumemute": return 0xAD;
                case "playpause": return 0xB3;
                case "nexttrack": return 0xB0;
                case "prevtrack": return 0xB1;
                case "stopmedia": return 0xB2;
                case "minus": case "-": return 0xBD;
                case "plus": case "=": return 0xBB;
                case "comma": case ",": return 0xBC;
                case "period": case ".": return 0xBE;
                case "slash": case "/": return 0xBF;
                case "semicolon": case ";": return 0xBA;
                case "quote": case "'": return 0xDE;
                case "[": return 0xDB;
                case "]": return 0xDD;
                case "backslash": case "\\": return 0xDC;
                case "`": return 0xC0;
            }
            return -1;
        }

        static string Hotkey(string combo)
        {
            if (combo == null) combo = "";
            string[] parts = combo.ToLowerInvariant().Split('+');
            List<int> mods = new List<int>();
            int key = -1;
            foreach (string raw in parts)
            {
                string p = raw.Trim();
                if (p.Length == 0) continue;
                if (p == "ctrl" || p == "control") mods.Add(0x11);
                else if (p == "shift") mods.Add(0x10);
                else if (p == "alt") mods.Add(0x12);
                else if (p == "win" || p == "windows" || p == "cmd" || p == "meta") mods.Add(0x5B);
                else
                {
                    key = VkOf(p);
                    if (key < 0) throw new Exception("unknown key: " + p);
                }
            }
            if (key < 0 && mods.Count == 0) throw new Exception("no hotkey set");
            foreach (int m in mods) { KeyEvent(m, false); Thread.Sleep(8); }
            if (key >= 0) { KeyEvent(key, false); Thread.Sleep(8); KeyEvent(key, true); Thread.Sleep(8); }
            for (int i = mods.Count - 1; i >= 0; i--) { KeyEvent(mods[i], true); Thread.Sleep(8); }
            return "{}";
        }

        // ---- app icon as a 112x112 PNG (base64) ----
        static string IconPng(string path)
        {
            if (path == null || path.Length == 0) return "";
            Icon ico = null;
            try
            {
                IntPtr[] hs = new IntPtr[1];
                uint[] ids = new uint[1];
                uint n = PrivateExtractIcons(path, 0, 128, 128, hs, ids, 1, 0);
                if (n > 0 && hs[0] != IntPtr.Zero)
                {
                    ico = (Icon)Icon.FromHandle(hs[0]).Clone();
                    DestroyIcon(hs[0]);
                }
            }
            catch { }
            if (ico == null)
            {
                try { ico = Icon.ExtractAssociatedIcon(path); } catch { }
            }
            if (ico == null) return "";
            try
            {
                using (Bitmap bmp = new Bitmap(112, 112, PixelFormat.Format32bppArgb))
                using (Graphics g = Graphics.FromImage(bmp))
                {
                    g.Clear(Color.FromArgb(24, 26, 32));
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.SmoothingMode = SmoothingMode.HighQuality;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    using (Bitmap src = ico.ToBitmap())
                        g.DrawImage(src, new Rectangle(8, 8, 96, 96));
                    using (MemoryStream ms = new MemoryStream())
                    {
                        bmp.Save(ms, ImageFormat.Png);
                        return Convert.ToBase64String(ms.ToArray());
                    }
                }
            }
            finally { ico.Dispose(); }
        }

        static string IconFor(string kind, string name)
        {
            uint pid = 0;
            if (kind == "focus") pid = Foreground().primary;
            else if (kind == "app")
            {
                Process[] ps = Process.GetProcessesByName(Norm(name));
                if (ps.Length > 0) pid = (uint)ps[0].Id;
            }
            string png = pid == 0 ? "" : IconPng(ProcPath(pid));
            return "{\"png\":\"" + png + "\"}";
        }

        public static string Handle(string line)
        {
            string[] p = line.Split('\t');
            string id = p.Length > 0 ? p[0] : "";
            try
            {
                string cmd = p.Length > 1 ? p[1] : "";
                string a1 = p.Length > 2 ? p[2] : "";
                string a2 = p.Length > 3 ? p[3] : "";
                string a3 = p.Length > 4 ? p[4] : "";
                string r;
                switch (cmd)
                {
                    case "ping": r = "{}"; break;
                    case "devices": r = Devices(); break;
                    case "apps": r = Apps(); break;
                    case "diag": r = Diag(); break;
                    case "get": r = Target(a1, a2, false, 0, false); break;
                    case "set": r = Target(a1, a2, true, double.Parse(a3, CultureInfo.InvariantCulture), false); break;
                    case "mute": r = Target(a1, a2, false, 0, true); break;
                    case "icon": r = IconFor(a1, a2); break;
                    case "toggledevice": r = ToggleDevice(a1, a2); break;
                    case "media": r = Media(a1); break;
                    case "hotkey": r = Hotkey(a1); break;
                    default: throw new Exception("unknown command: " + cmd);
                }
                return id + "\tOK\t" + r;
            }
            catch (Exception e)
            {
                return id + "\tERR\t" + e.Message.Replace("\r", " ").Replace("\n", " ").Replace("\t", " ");
            }
        }
    }
}
'@

Add-Type -TypeDefinition $src -Language CSharp -ReferencedAssemblies System.Drawing


$cardSrc = @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.IO;

namespace VPCard
{
    public static class Card
    {
        public static string Render(string label, string text, double pct, bool muted, string iconB64)
        {
            int W = 200, H = 100;
            bool showBar = pct >= 0;
            if (pct < 0) pct = 0;
            if (pct > 100) pct = 100;
            using (Bitmap bmp = new Bitmap(W, H, PixelFormat.Format32bppArgb))
            {
                using (Graphics g = Graphics.FromImage(bmp))
                {
                    g.Clear(Color.Transparent);
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
                    using (Font small = new Font("Segoe UI", 13f, FontStyle.Regular, GraphicsUnit.Pixel))
                    using (Font big = new Font("Segoe UI Semibold", 30f, FontStyle.Regular, GraphicsUnit.Pixel))
                    using (SolidBrush white = new SolidBrush(Color.White))
                    using (SolidBrush dim = new SolidBrush(Color.FromArgb(210, 255, 255, 255)))
                    using (StringFormat sf = new StringFormat())
                    {
                        sf.Trimming = StringTrimming.EllipsisCharacter;
                        sf.FormatFlags = StringFormatFlags.NoWrap;
                        g.DrawString(label == null ? "" : label, small, dim, new RectangleF(8, 5, 184, 18), sf);
                        if (iconB64 != null && iconB64.Length > 0)
                        {
                            byte[] raw = Convert.FromBase64String(iconB64);
                            using (MemoryStream ms = new MemoryStream(raw))
                            using (Image im = Image.FromStream(ms))
                            {
                                g.DrawImage(im, new Rectangle(8, 26, 50, 50));
                            }
                        }
                        g.DrawString(text == null ? "" : text, big, white, new RectangleF(64, 31, 132, 40), sf);
                        int bx = 10, bw = 180, by = 83, bh = 8;
                        using (SolidBrush track = new SolidBrush(Color.FromArgb(70, 255, 255, 255)))
                        using (SolidBrush fill = new SolidBrush(muted ? Color.FromArgb(150, 150, 150) : Color.White))
                        {
                            if (showBar)
                            {
                                g.FillRectangle(track, bx, by, bw, bh);
                                int fw = (int)Math.Round(bw * pct / 100.0);
                                if (fw > 0) g.FillRectangle(fill, bx, by, fw, bh);
                            }
                        }
                    }
                }
                using (MemoryStream outMs = new MemoryStream())
                {
                    bmp.Save(outMs, ImageFormat.Png);
                    return Convert.ToBase64String(outMs.ToArray());
                }
            }
        }
    }
}
'@

# The card picture is optional: if it fails to compile the rest keeps working.
$cardOk = $false
try {
    Add-Type -TypeDefinition $cardSrc -Language CSharp -ReferencedAssemblies System.Drawing
    $cardOk = $true
}
catch { [Console]::Error.WriteLine("card renderer unavailable: " + $_.Exception.Message) }


$extraSrc = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Management;
using System.Runtime.InteropServices;
using Microsoft.Win32;

namespace VPX
{
    public static class Extras
    {
        [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
        delegate bool WinEnum(IntPtr h, IntPtr l);
        [DllImport("user32.dll")] static extern bool EnumWindows(WinEnum cb, IntPtr l);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
        [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
        [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] static extern int GetWindowLong(IntPtr h, int idx);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowTextLength(IntPtr h);
        [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int attr, out int val, int size);
        [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
        [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
        [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
        [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
        delegate bool MonitorEnumProc(IntPtr hMon, IntPtr hdc, IntPtr rect, IntPtr data);
        [DllImport("user32.dll")] static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr clip, MonitorEnumProc cb, IntPtr data);
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct PHYS { public IntPtr h; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string desc; }
        [DllImport("dxva2.dll")] static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr h, out uint n);
        [DllImport("dxva2.dll")] static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr h, uint n, [Out] PHYS[] arr);
        [DllImport("dxva2.dll")] static extern bool GetMonitorBrightness(IntPtr h, out uint min, out uint cur, out uint max);
        [DllImport("dxva2.dll")] static extern bool SetMonitorBrightness(IntPtr h, uint v);
        [DllImport("dxva2.dll")] static extern bool DestroyPhysicalMonitors(uint n, PHYS[] arr);

        static string Esc(string s) { return (s ?? "").Replace("\\", "\\\\").Replace("\"", "\\\""); }
        static string Num(double d) { return d.ToString("0.#", CultureInfo.InvariantCulture); }

        // ---- keys ----
        static bool IsExt(int vk) { return (vk >= 0x21 && vk <= 0x28) || vk == 0x2D || vk == 0x2E || vk == 0x5B; }
        static void Key(int vk, bool up) { keybd_event((byte)vk, 0, (IsExt(vk) ? 1u : 0u) | (up ? 2u : 0u), UIntPtr.Zero); }
        static void Tap(int vk) { Key(vk, false); Key(vk, true); }

        // ---- screen brightness ----
        static List<IntPtr> HMons()
        {
            List<IntPtr> l = new List<IntPtr>();
            MonitorEnumProc cb = delegate(IntPtr h, IntPtr hdc, IntPtr r, IntPtr d) { l.Add(h); return true; };
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, cb, IntPtr.Zero);
            GC.KeepAlive(cb);
            return l;
        }

        static List<PHYS> Phys()
        {
            List<PHYS> res = new List<PHYS>();
            foreach (IntPtr hm in HMons())
            {
                uint n;
                if (!GetNumberOfPhysicalMonitorsFromHMONITOR(hm, out n) || n == 0) continue;
                PHYS[] arr = new PHYS[n];
                if (GetPhysicalMonitorsFromHMONITOR(hm, n, arr)) res.AddRange(arr);
            }
            return res;
        }

        static int WmiGet()
        {
            try
            {
                using (ManagementObjectSearcher s = new ManagementObjectSearcher("root\\wmi", "SELECT CurrentBrightness FROM WmiMonitorBrightness"))
                {
                    foreach (ManagementObject o in s.Get()) return Convert.ToInt32(o["CurrentBrightness"]);
                }
            }
            catch { }
            return -1;
        }

        static bool WmiSet(int pct)
        {
            try
            {
                bool any = false;
                using (ManagementObjectSearcher s = new ManagementObjectSearcher("root\\wmi", "SELECT * FROM WmiMonitorBrightnessMethods"))
                {
                    foreach (ManagementObject o in s.Get())
                    {
                        o.InvokeMethod("WmiSetBrightness", new object[] { (uint)1, (byte)pct });
                        any = true;
                    }
                }
                return any;
            }
            catch { return false; }
        }

        static string Bright(string op, string arg)
        {
            double want = 0;
            if (op == "set") want = Math.Max(0, Math.Min(100, double.Parse(arg, CultureInfo.InvariantCulture)));
            int cur = WmiGet();
            if (cur >= 0)
            {
                if (op == "set" && WmiSet((int)Math.Round(want))) cur = (int)Math.Round(want);
                return "{\"vol\":" + cur + "}";
            }
            List<PHYS> list = Phys();
            if (list.Count == 0) throw new Exception("no adjustable display found");
            try
            {
                if (op == "set")
                {
                    int ok = 0;
                    foreach (PHYS p in list)
                    {
                        uint mn, c, mx;
                        if (!GetMonitorBrightness(p.h, out mn, out c, out mx) || mx <= mn) continue;
                        if (SetMonitorBrightness(p.h, (uint)Math.Round(mn + (mx - mn) * want / 100.0))) ok++;
                    }
                    if (ok == 0) throw new Exception("display does not accept brightness changes");
                    return "{\"vol\":" + Num(want) + "}";
                }
                foreach (PHYS p in list)
                {
                    uint mn, c, mx;
                    if (GetMonitorBrightness(p.h, out mn, out c, out mx) && mx > mn)
                        return "{\"vol\":" + Num((c - mn) * 100.0 / (mx - mn)) + "}";
                }
                throw new Exception("display does not report brightness");
            }
            finally { DestroyPhysicalMonitors((uint)list.Count, list.ToArray()); }
        }

        // ---- virtual desktops ----
        static string Desk(string op)
        {
            if (op == "left" || op == "right")
            {
                Key(0x11, false); Key(0x5B, false);
                Tap(op == "left" ? 0x25 : 0x27);
                Key(0x5B, true); Key(0x11, true);
            }
            int idx = 0, count = 1;
            try
            {
                using (RegistryKey k = Registry.CurrentUser.OpenSubKey(@"SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VirtualDesktops"))
                {
                    if (k != null)
                    {
                        byte[] ids = k.GetValue("VirtualDesktopIDs") as byte[];
                        byte[] cur = k.GetValue("CurrentVirtualDesktop") as byte[];
                        if (ids != null && ids.Length >= 16)
                        {
                            count = ids.Length / 16;
                            if (cur != null && cur.Length == 16)
                            {
                                for (int i = 0; i < count; i++)
                                {
                                    bool eq = true;
                                    for (int j = 0; j < 16; j++) if (ids[i * 16 + j] != cur[j]) { eq = false; break; }
                                    if (eq) { idx = i; break; }
                                }
                            }
                        }
                    }
                }
            }
            catch { }
            return "{\"idx\":" + idx + ",\"count\":" + count + "}";
        }

        // ---- Alt+Tab: Alt stays held while the knob turns, released by "commit" (or after 2.5 s of quiet) ----
        static bool altHeld = false;
        static DateTime altAt = DateTime.MinValue;
        static System.Threading.Timer watchdog = null;

        static string AltTab(string op)
        {
            lock (typeof(Extras))
            {
                if (op == "commit")
                {
                    if (altHeld) { Key(0x12, true); altHeld = false; }
                    return "{}";
                }
                if (watchdog == null)
                {
                    watchdog = new System.Threading.Timer(delegate(object o)
                    {
                        lock (typeof(Extras))
                        {
                            if (altHeld && (DateTime.UtcNow - altAt).TotalMilliseconds > 2500) { Key(0x12, true); altHeld = false; }
                        }
                    }, null, 500, 500);
                }
                if (!altHeld) { Key(0x12, false); altHeld = true; }
                altAt = DateTime.UtcNow;
                if (op == "prev") Key(0x10, false);
                Tap(0x09);
                if (op == "prev") Key(0x10, true);
            }
            return "{}";
        }

        // ---- browser tabs: Ctrl+Tab / Ctrl+Shift+Tab, only when the wanted app is in front ----
        static string FgName()
        {
            try
            {
                uint pid;
                GetWindowThreadProcessId(GetForegroundWindow(), out pid);
                return Process.GetProcessById((int)pid).ProcessName.ToLowerInvariant();
            }
            catch { return ""; }
        }

        static IntPtr prevWin = IntPtr.Zero;

        static void Focus(IntPtr h)
        {
            if (IsIconic(h)) ShowWindow(h, 9);
            keybd_event(0x12, 0, 0, UIntPtr.Zero); keybd_event(0x12, 0, 2, UIntPtr.Zero);
            SetForegroundWindow(h);
            System.Threading.Thread.Sleep(60);
        }

        // Top-most (most recently used) real window of the wanted app on the current virtual desktop.
        static IntPtr FindWindowOf(string want)
        {
            IntPtr found = IntPtr.Zero;
            WinEnum cb = delegate (IntPtr h, IntPtr l)
            {
                try
                {
                    if (!IsWindowVisible(h)) return true;
                    if (GetWindow(h, 4) != IntPtr.Zero) return true;              // has an owner: popup / dialog
                    if ((GetWindowLong(h, -20) & 0x80) != 0) return true;         // WS_EX_TOOLWINDOW
                    if (GetWindowTextLength(h) == 0) return true;
                    int cloaked = 0;
                    if (DwmGetWindowAttribute(h, 14, out cloaked, 4) == 0 && cloaked != 0) return true; // other virtual desktop
                    uint pid; GetWindowThreadProcessId(h, out pid);
                    string n = Process.GetProcessById((int)pid).ProcessName.ToLowerInvariant();
                    if (n.IndexOf(want, StringComparison.Ordinal) < 0) return true;
                    found = h; return false;                                      // first match from the top wins
                }
                catch { return true; }
            };
            EnumWindows(cb, IntPtr.Zero);
            GC.KeepAlive(cb);
            return found;
        }

        static string BrowserTab(string dir, string only)
        {
            if (dir == "restore")
            {
                IntPtr h = prevWin; prevWin = IntPtr.Zero;
                if (h != IntPtr.Zero && IsWindow(h)) Focus(h);
                return "{\"ok\":true}";
            }
            string want = (only ?? "").Trim().ToLowerInvariant();
            if (want.EndsWith(".exe")) want = want.Substring(0, want.Length - 4);
            string fg = FgName();
            if (want.Length > 0 && fg.IndexOf(want, StringComparison.Ordinal) < 0)
            {
                IntPtr w = FindWindowOf(want);
                if (w == IntPtr.Zero) return "{\"ok\":false,\"fg\":\"" + Esc(fg) + "\"}";
                if (prevWin == IntPtr.Zero) prevWin = GetForegroundWindow();
                Focus(w);
                fg = FgName();
                if (fg.IndexOf(want, StringComparison.Ordinal) < 0) { prevWin = IntPtr.Zero; return "{\"ok\":false,\"fg\":\"" + Esc(fg) + "\"}"; }
            }
            Key(0x11, false);
            if (dir == "prev") Key(0x10, false);
            Tap(0x09);
            if (dir == "prev") Key(0x10, true);
            Key(0x11, true);
            return "{\"ok\":true,\"fg\":\"" + Esc(fg) + "\"}";
        }

        public static string Handle(string[] p)
        {
            string cmd = p.Length > 1 ? p[1] : "";
            string a1 = p.Length > 2 ? p[2] : "";
            string a2 = p.Length > 3 ? p[3] : "";
            switch (cmd)
            {
                case "bright": return Bright(a1, a2);
                case "desk": return Desk(a1);
                case "altab": return AltTab(a1);
                case "tab": return BrowserTab(a1, a2);
            }
            throw new Exception("unknown command: " + cmd);
        }
    }
}
'@

# Optional extras (brightness, desktops, Alt+Tab, browser tabs): if this fails to compile the rest keeps working.
$extraOk = $false
try {
    Add-Type -TypeDefinition $extraSrc -Language CSharp -ReferencedAssemblies System.Management
    $extraOk = $true
}
catch { [Console]::Error.WriteLine("extras unavailable: " + $_.Exception.Message) }

$utf8 = New-Object System.Text.UTF8Encoding($false)
$stdin = New-Object System.IO.StreamReader([Console]::OpenStandardInput(), $utf8)
$stdout = New-Object System.IO.StreamWriter([Console]::OpenStandardOutput(), $utf8)
$stdout.AutoFlush = $true
$stdout.NewLine = "`n"

$stdout.WriteLine("0`tREADY`t{}")

while ($true) {
    $line = $stdin.ReadLine()
    if ($line -eq $null) { break }
    if ($line.Length -eq 0) { continue }
    $parts = $line.Split("`t")
    if ($parts.Length -gt 1 -and $parts[1] -eq "card") {
        try {
            if (-not $cardOk) { throw "card renderer not available" }
            $pc = [double]::Parse($parts[4], [System.Globalization.CultureInfo]::InvariantCulture)
            $png = [VPCard.Card]::Render($parts[2], $parts[3], $pc, ($parts[5] -eq "1"), $parts[6])
            $stdout.WriteLine($parts[0] + "`tOK`t{`"png`":`"" + $png + "`"}")
        }
        catch {
            $msg = ([string]$_.Exception.Message) -replace "[`r`n`t]", " "
            $stdout.WriteLine($parts[0] + "`tERR`t" + $msg)
        }
    }
    elseif ($parts.Length -gt 1 -and @("bright", "desk", "altab", "tab") -contains $parts[1]) {
        try {
            if (-not $extraOk) { throw "extras not available" }
            $r = [VPX.Extras]::Handle([string[]]$parts)
            $stdout.WriteLine($parts[0] + "`tOK`t" + $r)
        }
        catch {
            $msg = ([string]$_.Exception.Message) -replace "[`r`n`t]", " "
            $stdout.WriteLine($parts[0] + "`tERR`t" + $msg)
        }
    }
    else {
        $stdout.WriteLine([VP.Audio]::Handle($line))
    }
}
