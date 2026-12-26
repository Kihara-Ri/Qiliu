import { invoke } from "@tauri-apps/api/core";
import { element, setAvatar } from "./dom";

interface BilibiliAuthStatus {
  status: "guest" | "authenticated" | "expired" | "unavailable";
  authenticated: boolean;
  userName: string;
  avatarUrl: string;
  userId: string;
  detail: string;
}

interface BilibiliQrLogin {
  imageDataUrl: string;
  expiresInSeconds: number;
}

interface BilibiliQrPoll {
  status: "authenticated" | "scanned" | "unscanned" | "expired";
  message: string;
  auth: BilibiliAuthStatus | null;
}

function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

interface AccountActions {
  activeRoom(): string | null;
  restart(source: string): void;
}

export function setupBilibiliAccount({ activeRoom, restart }: AccountActions) {
  const bilibiliAccount = element<HTMLElement>("bilibili-account");
  const bilibiliAccountStatus = element<HTMLOutputElement>("bilibili-account-status");
  const bilibiliAccountAvatar = element<HTMLImageElement>("bilibili-account-avatar");
  const bilibiliAccountMark = element<HTMLElement>("bilibili-account-mark");
  const bilibiliAccountName = element<HTMLElement>("bilibili-account-name");
  const bilibiliAccountDetail = element<HTMLElement>("bilibili-account-detail");
  const bilibiliLogin = element<HTMLButtonElement>("bilibili-login");
  const bilibiliLogout = element<HTMLButtonElement>("bilibili-logout");
  const bilibiliQrPanel = element<HTMLElement>("bilibili-qr-panel");
  const bilibiliQrImage = element<HTMLImageElement>("bilibili-qr-image");
  const bilibiliQrStatus = element<HTMLElement>("bilibili-qr-status");
  const bilibiliQrRefresh = element<HTMLButtonElement>("bilibili-qr-refresh");
  let qrPollTimer: number | undefined;
  let qrLoginGeneration = 0;
  let lastBilibiliQn: number | null = null;
  let upgradeTimer: number | undefined;

  bilibiliLogin.addEventListener("click", () => void startBilibiliQrLogin());
  bilibiliQrRefresh.addEventListener("click", () => void startBilibiliQrLogin());
  bilibiliLogout.addEventListener("click", () => void logoutBilibili());

  async function refreshBilibiliAuthStatus(): Promise<void> {
    const generation = qrLoginGeneration;
    bilibiliLogin.disabled = true;
    try {
      const status = await invoke<BilibiliAuthStatus>("get_bilibili_auth_status");
      if (generation !== qrLoginGeneration) return;
      renderBilibiliAuthStatus(status);
      if (status.authenticated) maybeUpgradeActiveBilibiliAfterAuth();
    } catch (error) {
      if (generation !== qrLoginGeneration) return;
      renderBilibiliAuthStatus({
        status: "unavailable",
        authenticated: false,
        userName: "",
        avatarUrl: "",
        userId: "",
        detail: `暂时无法读取登录状态：${errorMessage(error)}`,
      });
    } finally {
      if (generation === qrLoginGeneration) bilibiliLogin.disabled = false;
    }
  }

  function renderBilibiliAuthStatus(status: BilibiliAuthStatus): void {
    bilibiliAccount.dataset.status = status.status;
    bilibiliAccountStatus.textContent = accountStatusLabel(status);
    bilibiliAccountName.textContent = status.authenticated
      ? status.userName || "已保存登录账号"
      : status.status === "expired"
        ? "登录已失效"
        : "未登录";
    bilibiliAccountDetail.textContent = status.detail
      || (status.authenticated
        ? "播放时会按这个账号可用的实际最高档位取流。"
        : "游客仍可播放；扫码后可使用账号开放的更高画质。");
    bilibiliLogin.hidden = status.authenticated;
    bilibiliLogout.hidden = !status.authenticated;
    setAvatar(bilibiliAccountAvatar, status.avatarUrl);
    bilibiliAccountMark.hidden = Boolean(status.avatarUrl);
    bilibiliAccountAvatar.onerror = () => {
      bilibiliAccountAvatar.hidden = true;
      bilibiliAccountMark.hidden = false;
    };
  }

  function accountStatusLabel(status: BilibiliAuthStatus): string {
    if (status.status === "authenticated") return "已登录";
    if (status.status === "expired") return "已失效";
    if (status.status === "unavailable") return status.authenticated ? "待验证" : "不可用";
    return "游客";
  }

  async function startBilibiliQrLogin(): Promise<void> {
    const generation = ++qrLoginGeneration;
    window.clearTimeout(qrPollTimer);
    qrPollTimer = undefined;
    bilibiliLogin.disabled = true;
    bilibiliQrRefresh.hidden = true;
    bilibiliQrPanel.hidden = false;
    bilibiliQrPanel.dataset.state = "loading";
    bilibiliQrImage.removeAttribute("src");
    bilibiliQrStatus.textContent = "正在生成安全登录二维码…";

    try {
      const login = await invoke<BilibiliQrLogin>("start_bilibili_qr_login");
      if (generation !== qrLoginGeneration) return;
      bilibiliQrPanel.dataset.state = "waiting";
      bilibiliQrImage.src = login.imageDataUrl;
      bilibiliQrStatus.textContent = `请使用哔哩哔哩客户端扫码（${Math.round(login.expiresInSeconds / 60)} 分钟内有效）`;
      window.requestAnimationFrame(() => {
        if (generation === qrLoginGeneration) {
          bilibiliQrPanel.scrollIntoView({ behavior: "smooth", block: "center" });
        }
      });
      qrPollTimer = window.setTimeout(() => void pollBilibiliQrLogin(generation), 700);
    } catch (error) {
      if (generation !== qrLoginGeneration) return;
      bilibiliQrPanel.dataset.state = "error";
      bilibiliQrStatus.textContent = `二维码生成失败：${errorMessage(error)}`;
      bilibiliQrRefresh.hidden = false;
    } finally {
      if (generation === qrLoginGeneration) bilibiliLogin.disabled = false;
    }
  }

  async function pollBilibiliQrLogin(generation: number): Promise<void> {
    if (generation !== qrLoginGeneration) return;
    try {
      const result = await invoke<BilibiliQrPoll>("poll_bilibili_qr_login");
      if (generation !== qrLoginGeneration) return;
      bilibiliQrStatus.textContent = result.message;
      bilibiliQrPanel.dataset.state = result.status;

      if (result.status === "authenticated" && result.auth) {
        renderBilibiliAuthStatus(result.auth);
        bilibiliQrRefresh.hidden = true;
        restartActiveBilibiliSource();
        qrPollTimer = window.setTimeout(() => {
          if (generation === qrLoginGeneration) bilibiliQrPanel.hidden = true;
        }, 1_100);
        return;
      }
      if (result.status === "expired") {
        bilibiliQrRefresh.hidden = false;
        return;
      }
      qrPollTimer = window.setTimeout(() => void pollBilibiliQrLogin(generation), 1_500);
    } catch (error) {
      if (generation !== qrLoginGeneration) return;
      bilibiliQrPanel.dataset.state = "error";
      bilibiliQrStatus.textContent = `扫码状态查询失败：${errorMessage(error)}`;
      bilibiliQrRefresh.hidden = false;
    }
  }

  async function logoutBilibili(): Promise<void> {
    cancelBilibiliQrPolling();
    bilibiliLogout.disabled = true;
    try {
      const status = await invoke<BilibiliAuthStatus>("logout_bilibili");
      renderBilibiliAuthStatus(status);
      bilibiliQrPanel.hidden = true;
      restartActiveBilibiliSource();
    } catch (error) {
      bilibiliAccountDetail.textContent = `退出登录失败：${errorMessage(error)}`;
    } finally {
      bilibiliLogout.disabled = false;
    }
  }

  function cancelBilibiliQrPolling(): void {
    qrLoginGeneration += 1;
    window.clearTimeout(qrPollTimer);
    qrPollTimer = undefined;
  }

  function restartActiveBilibiliSource(): void {
    window.clearTimeout(upgradeTimer);
    const source = activeRoom();
    if (source) restart(source);
  }

  function maybeUpgradeActiveBilibiliAfterAuth(attempt = 0): void {
    const source = activeRoom();
    if (!source) return;
    if (lastBilibiliQn !== null) {
      if (lastBilibiliQn < 10_000) restart(source);
      return;
    }
    if (attempt >= 4) {
      restart(source);
      return;
    }
    upgradeTimer = window.setTimeout(() => maybeUpgradeActiveBilibiliAfterAuth(attempt + 1), 500);
  }

  return {
    refresh: refreshBilibiliAuthStatus,
    onSourceChange() {
      window.clearTimeout(upgradeTimer);
      lastBilibiliQn = null;
    },
    onQuality(label: string) {
      const qn = /\bQN\s+(\d+)\b/u.exec(label)?.[1];
      lastBilibiliQn = qn ? Number(qn) : null;
    },
    dispose() {
      window.clearTimeout(upgradeTimer);
      cancelBilibiliQrPolling();
    },
  };
}
