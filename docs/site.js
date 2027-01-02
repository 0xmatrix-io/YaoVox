const $ = (selector) => document.querySelector(selector);
const reduced = matchMedia("(prefers-reduced-motion: reduce)");
const scene = $(".scene"),
  bubble = $(".bubble div");
const original = bubble.innerHTML;
const heights = [
  5, 9, 16, 22, 12, 28, 50, 37, 17, 63, 80, 33, 49, 30, 16, 26, 60, 39, 23, 41, 63, 48, 33, 71, 83, 58, 29,
  21, 17, 33, 65, 78, 52, 44, 67, 33, 22, 14, 25, 49, 60, 30, 19, 41, 75, 43, 31, 28, 53, 28, 18, 10, 21, 14,
  7,
];
for (const [i, h] of heights.entries()) {
  const bar = document.createElement("b");
  bar.style.height = h + "%";
  bar.style.setProperty("--delay", -(i % 7) * 0.09 + "s");
  $(".wave").append(bar);
}
let timers = [];
const labels = {
  power: "电脑操作 · 说出你的口令",
  left: "切到上一个窗口",
  right: "切到下一个窗口",
  up: "选择上一项",
  down: "选择下一项",
  back: "返回 · 取消当前操作",
  home: "显示遥声控制器",
  plus: "自定义 · Tab 补全",
  minus: "自定义 · 调低音量",
  menu: "列出当前窗口选项",
  tv: "进入指针模式",
  enter: "双击确认键　⌘ + 回车",
};
function setChoice(key, index) {
  document
    .querySelectorAll("[" + key + "]")
    .forEach((el) => el.setAttribute("aria-pressed", String(el.getAttribute(key) === String(index))));
}
const shots = [
  ["media/shortcut.png", "Mac 五行键盘，确认键双击绑定 ⌘ + 回车"],
  ["keymap.png", "按应用设置单击、双击、长按"],
];
function showShot(index) {
  setChoice("data-shot", index);
  const [src, alt] = shots[index];
  $("#keypic").src = src;
  $("#keypic").alt = alt;
  $("#shot").ariaLabel = "放大查看" + alt;
}
$(".controller").addEventListener("click", (event) => {
  const key = event.target.closest("button")?.dataset.action;
  if (!key) return;
  timers.forEach(clearTimeout);
  timers = [];
  scene.classList.remove("speaking");
  if (key === "mic") {
    scene.classList.add("speaking");
    bubble.textContent = "正在听写…";
    const updates = ["周五", "周五我们约个会议。", original, "周六我们约个会议。"];
    updates.forEach((text, i) =>
      timers.push(
        setTimeout(() => {
          bubble.innerHTML = text;
          if (i === 2) scene.classList.remove("speaking");
        }, [450, 1000, 2000, 3900][i]),
      ),
    );
  } else {
    bubble.textContent = labels[key];
    if (key === "enter") {
      showShot(0);
      $("#keys").scrollIntoView({ behavior: reduced.matches ? "instant" : "smooth" });
    }
  }
  timers.push(setTimeout(() => (bubble.innerHTML = original), 5500));
});
document
  .querySelectorAll("[data-shot]")
  .forEach((button) => (button.onclick = () => showShot(Number(button.dataset.shot))));
document.querySelectorAll("[data-view]").forEach(
  (button) =>
    (button.onclick = () => {
      setChoice("data-view", button.dataset.view);
      document.querySelectorAll(".stats").forEach((el) => (el.hidden = el.id !== button.dataset.view));
    }),
);
const dialog = $("#zoom");
$("#shot").onclick = () => {
  dialog.querySelector("img").src = $("#keypic").src;
  dialog.querySelector("img").alt = $("#keypic").alt;
  dialog.showModal();
};
dialog.onclick = (e) => {
  if (e.target.tagName !== "IMG") dialog.close();
};
const voice = $("#capsule"),
  film = $("#film");
$("#replay").onclick = () => {
  if (voice.paused) {
    film.pause();
    if (voice.ended) voice.currentTime = 0;
    voice.play().catch(() => (voice.controls = true));
  } else voice.pause();
};
voice.onplay = () => {
  $("#replay span").textContent = "暂停演示";
  $("#replay use").setAttribute("href", "#pause");
};
voice.onpause = () => {
  $("#replay span").textContent = voice.ended ? "重新播放" : "继续播放";
  $("#replay use").setAttribute("href", "#play");
};
const draftDemo = $("#draft"),
  liveDemo = $("#live"),
  replaceWord = $("#replace-word");
function renderDraft(replaced) {
  draftDemo.classList.toggle("replaced", replaced);
  $("#draft mark").textContent = replaced ? "周六" : "周五";
  $("#replace-word span").textContent = replaced ? "还原示例" : "试试「改成周六」";
  $("#replace-word use").setAttribute("href", replaced ? "#undo" : "#mic");
}
replaceWord.onclick = () => renderDraft(!draftDemo.classList.contains("replaced"));
document.querySelectorAll("[data-voice]").forEach(
  (button) =>
    (button.onclick = () => {
      const draft = button.dataset.voice === "draft";
      if (liveDemo.hidden === draft) return;
      setChoice("data-voice", button.dataset.voice);
      $("#voice-title").textContent = draft ? "写进草稿，照样能改。" : "说到一半，随时改口。";
      liveDemo.hidden = draft;
      draftDemo.hidden = !draft;
      if (draft) {
        voice.pause();
        renderDraft(false);
      } else if (!reduced.matches && film.paused) {
        voice.currentTime = 0;
        voice.play().catch(() => {});
      }
    }),
);
film.onplay = () => voice.pause();
$(".watch").onclick = () => {
  film.play().catch(() => {});
};
if (!reduced.matches && "IntersectionObserver" in window) {
  const observer = new IntersectionObserver(
    (entries) => {
      if (entries[0].intersectionRatio > 0.7 && film.paused && !liveDemo.hidden) {
        observer.disconnect();
        voice.play().catch(() => {});
      }
    },
    { threshold: 0.75 },
  );
  observer.observe(voice);
}
