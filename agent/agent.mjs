// FairFill agent: mirrors the real TSLAc Chainlink NAV from Base mainnet into
// the Base Sepolia NAVFeed, sets up demo plans from several wallets, and pokes
// due buys (rotating the poker across wallets to prove poking is permissionless).
//
// Usage:
//   node agent.mjs setup    — create demo wallets, fund them, create plans
//   node agent.mjs loop     — mirror NAV + poke due buys until plans complete
//   node agent.mjs status   — print plans and the fill ledger
import { ethers } from "ethers";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const dir = path.dirname(fileURLToPath(import.meta.url));
const root = path.join(dir, "..");
const envPath = path.join(root, ".env");
const depPath = path.join(root, "deployments.json");

function loadEnv() {
  const out = {};
  for (const line of fs.readFileSync(envPath, "utf8").split("\n")) {
    const m = line.match(/^([A-Z0-9_]+)=(.*)$/);
    if (m) out[m[1]] = m[2];
  }
  return out;
}
function saveEnvVar(k, v) {
  let txt = fs.readFileSync(envPath, "utf8");
  if (new RegExp(`^${k}=`, "m").test(txt)) txt = txt.replace(new RegExp(`^${k}=.*$`, "m"), `${k}=${v}`);
  else txt += `${k}=${v}\n`;
  fs.writeFileSync(envPath, txt, { mode: 0o600 });
}

const env = loadEnv();
const SEPOLIA = env.BASE_SEPOLIA_RPC || "https://sepolia.base.org";
const MAINNET = env.BASE_MAINNET_RPC || "https://mainnet.base.org";
const MAINNET_TSLA_FEED = "0xFaf869185383a24F8cb00e27BdA6b63B9905DCb4"; // real Chainlink TSLA NAV, Base mainnet

const FEED_ABI = [
  "function latestRoundData() view returns (uint80,int256,uint256,uint256,uint80)",
  "function updateAnswer(int256)",
];
const ERC20_ABI = [
  "function balanceOf(address) view returns (uint256)",
  "function approve(address,uint256) returns (bool)",
  "function faucet()",
  "function transfer(address,uint256) returns (bool)",
];
const AMM_ABI = ["function spotPrice() view returns (uint256)", "function reserveUSD() view returns (uint256)", "function reserveStock() view returns (uint256)"];
const FF_ABI = [
  "function createPlan(uint256,uint64,uint32) returns (uint256)",
  "function poke(uint256) returns (uint256)",
  "function planCount() view returns (uint256)",
  "function fillCount() view returns (uint256)",
  "function getPlan(uint256) view returns (address,uint256,uint64,uint32,uint32,uint64,uint256,bool)",
  "function getFill(uint256) view returns (uint256,address,address,uint256,uint256,uint256,uint256,int256,uint64)",
  "function isDue(uint256) view returns (bool)",
  "function navPrice() view returns (uint256)",
];

const dep = JSON.parse(fs.readFileSync(depPath, "utf8"));
const sep = new ethers.JsonRpcProvider(SEPOLIA);
const main = new ethers.JsonRpcProvider(MAINNET);
const deployer = new ethers.Wallet(env.DEPLOYER_KEY, sep);

const usd = new ethers.Contract(dep.usd, ERC20_ABI, sep);
const feedSep = new ethers.Contract(dep.feed, FEED_ABI, sep);
const amm = new ethers.Contract(dep.amm, AMM_ABI, sep);
const ff = new ethers.Contract(dep.fairfill, FF_ABI, sep);

const fmtUSD = (v) => (Number(v) / 1e6).toFixed(2);
const fmtPx = (v) => (Number(v) / 1e8).toFixed(3);

async function mirrorNAV() {
  const mainFeed = new ethers.Contract(MAINNET_TSLA_FEED, FEED_ABI, main);
  const [, answer] = await mainFeed.latestRoundData();
  const [, current] = await feedSep.latestRoundData();
  if (answer !== current) {
    const tx = await feedSep.connect(deployer).updateAnswer(answer);
    await tx.wait();
    console.log(`[nav] mirrored real mainnet NAV ${fmtPx(answer)} (tx ${tx.hash})`);
  } else {
    console.log(`[nav] mirror up to date at ${fmtPx(answer)}`);
  }
  return answer;
}

function userWallets() {
  const e = loadEnv();
  const list = [];
  for (let i = 1; i <= 3; i++) {
    if (e[`USER${i}_KEY`]) list.push(new ethers.Wallet(e[`USER${i}_KEY`], sep));
  }
  return list;
}

async function setup() {
  await mirrorNAV();
  // create demo user wallets if missing
  for (let i = 1; i <= 3; i++) {
    if (!loadEnv()[`USER${i}_KEY`]) {
      const w = ethers.Wallet.createRandom();
      saveEnvVar(`USER${i}_KEY`, w.privateKey);
      saveEnvVar(`USER${i}_ADDRESS`, w.address);
      console.log(`[setup] created demo user ${i}: ${w.address}`);
    }
  }
  const users = userWallets();
  // fund users with gas
  for (const u of users) {
    const bal = await sep.getBalance(u.address);
    if (bal < ethers.parseEther("0.001")) {
      const tx = await deployer.sendTransaction({ to: u.address, value: ethers.parseEther("0.002") });
      await tx.wait();
      console.log(`[setup] funded ${u.address} with 0.002 ETH (tx ${tx.hash})`);
    }
    const usdBal = await usd.balanceOf(u.address);
    if (usdBal < 1000n * 10n ** 6n) {
      const tx = await usd.connect(u).faucet();
      await tx.wait();
      console.log(`[setup] faucet for ${u.address} (tx ${tx.hash})`);
    }
  }
  const specs = [
    { who: deployer, per: 25, interval: 120, buys: 3, label: "deployer" },
    { who: users[0], per: 100, interval: 90, buys: 4, label: "user1" },
    { who: users[1], per: 250, interval: 150, buys: 3, label: "user2" },
    { who: users[2], per: 50, interval: 60, buys: 5, label: "user3" },
  ];
  const existing = Number(await ff.planCount());
  if (existing >= specs.length) {
    console.log(`[setup] ${existing} plans already exist, skipping plan creation`);
    return;
  }
  for (const s of specs.slice(existing)) {
    const total = BigInt(s.per) * 10n ** 6n * BigInt(s.buys);
    const wusd = usd.connect(s.who);
    const bal = await wusd.balanceOf(s.who.address);
    if (bal < total) {
      const tx = await wusd.faucet();
      await tx.wait();
    }
    let tx = await wusd.approve(dep.fairfill, total);
    await tx.wait();
    tx = await ff.connect(s.who).createPlan(BigInt(s.per) * 10n ** 6n, s.interval, s.buys);
    const rc = await tx.wait();
    console.log(`[setup] plan by ${s.label} (${s.who.address}): ${s.per} tUSD x ${s.buys} every ${s.interval}s (tx ${rc.hash})`);
  }
}

async function status() {
  const nav = await ff.navPrice();
  const spot = await amm.spotPrice();
  console.log(`NAV ${fmtPx(nav)} | AMM spot ${fmtPx(spot)} | plans ${await ff.planCount()} | fills ${await ff.fillCount()}`);
  const n = Number(await ff.fillCount());
  for (let i = 0; i < n; i++) {
    const f = await ff.getFill(i);
    console.log(
      ` fill #${i}: plan ${f[0]} owner ${f[1].slice(0, 10)}… poker ${f[2].slice(0, 10)}… spent ${fmtUSD(f[3])} tUSD got ${(Number(f[4]) / 1e8).toFixed(6)} mTSLA @ ${fmtPx(f[5])} vs NAV ${fmtPx(f[6])} (${Number(f[7]) / 100}%)`
    );
  }
}

async function loop() {
  const pokers = [deployer, ...userWallets()];
  let round = 0;
  for (;;) {
    round++;
    await mirrorNAV();
    const count = Number(await ff.planCount());
    let allDone = true;
    for (let id = 0; id < count; id++) {
      const p = await ff.getPlan(id);
      const active = p[7];
      if (active) allDone = false;
      if (active && (await ff.isDue(id))) {
        // a poker who is NOT the plan owner, rotating, proves anyone can trigger
        const poker = pokers[(id + round) % pokers.length].address === p[0] ? pokers[(id + round + 1) % pokers.length] : pokers[(id + round) % pokers.length];
        try {
          const tx = await ff.connect(poker).poke(id);
          const rc = await tx.wait();
          console.log(`[poke] plan ${id} poked by ${poker.address.slice(0, 10)}… (tx ${rc.hash})`);
        } catch (e) {
          console.log(`[poke] plan ${id} failed: ${e.shortMessage || e.message}`);
        }
      }
    }
    await status();
    if (allDone) {
      console.log("[loop] all plans complete");
      break;
    }
    await new Promise((r) => setTimeout(r, 15000));
  }
}

const mode = process.argv[2];
if (mode === "setup") await setup();
else if (mode === "loop") await loop();
else if (mode === "status") await status();
else if (mode === "mirror") await mirrorNAV();
else console.log("usage: node agent.mjs [setup|loop|status|mirror]");
