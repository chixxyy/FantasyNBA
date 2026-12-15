<script setup lang="ts">
import { ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useAuthStore } from '@/stores/auth'
import { errMsg } from '@/lib/errors'

const auth = useAuthStore()
const route = useRoute()
const router = useRouter()

const mode = ref<'signin' | 'signup'>('signin')
const email = ref('')
const password = ref('')
const error = ref('')
const notice = ref('')
const busy = ref(false)

function fillMock(n: 1 | 2) {
  mode.value = 'signin'
  email.value = `mock${n}@fantasy.test`
  password.value = 'password123'
  error.value = ''
}

async function submit() {
  busy.value = true
  error.value = ''
  notice.value = ''
  try {
    if (mode.value === 'signin') {
      await auth.signIn(email.value, password.value)
      router.push((route.query.next as string) || '/team')
    } else {
      const res = await auth.signUp(email.value, password.value)
      if (res.needsConfirm) {
        notice.value = '註冊成功！請至信箱點擊驗證連結後再登入（或於 Supabase 後台關閉 Email Confirm）。'
        mode.value = 'signin'
      } else {
        router.push('/lobby')
      }
    }
  } catch (e) {
    error.value = errMsg(e)
  } finally {
    busy.value = false
  }
}
</script>

<template>
  <div class="mx-auto mt-10 max-w-sm rounded border border-gray-300 bg-white p-5">
    <div class="mb-4 flex border-b border-gray-200 text-sm font-semibold">
      <button
        type="button"
        class="flex-1 border-b-2 pb-2"
        :class="mode === 'signin' ? 'border-brand text-brand' : 'border-transparent text-gray-500'"
        @click="mode = 'signin'; error = ''"
      >
        登入
      </button>
      <button
        type="button"
        class="flex-1 border-b-2 pb-2"
        :class="mode === 'signup' ? 'border-brand text-brand' : 'border-transparent text-gray-500'"
        @click="mode = 'signup'; error = ''"
      >
        註冊新帳號
      </button>
    </div>

    <form class="space-y-3" @submit.prevent="submit">
      <input v-model="email" type="email" required placeholder="電子郵件" class="w-full rounded border border-gray-300 px-3 py-2 text-sm" />
      <input
        v-model="password"
        type="password"
        required
        minlength="6"
        placeholder="密碼（至少 6 碼）"
        class="w-full rounded border border-gray-300 px-3 py-2 text-sm"
      />
      <p v-if="error" class="text-xs text-red-600">{{ error }}</p>
      <p v-if="notice" class="rounded bg-green-50 p-2 text-xs text-green-800">{{ notice }}</p>
      <button class="btn-primary w-full !py-2" :disabled="busy">
        {{ busy ? '處理中…' : mode === 'signin' ? '登入' : '註冊並開始' }}
      </button>
    </form>

    <div class="mt-4 space-y-1.5 border-t border-gray-100 pt-3 text-[11px] text-gray-500">
      <div>測試帳號（密碼皆為 <code>password123</code>）：</div>
      <div class="flex flex-wrap gap-2">
        <button type="button" class="rounded border border-gray-300 px-2 py-0.5 hover:bg-gray-50" @click="fillMock(1)">
          代入 mock1@fantasy.test
        </button>
        <button type="button" class="rounded border border-gray-300 px-2 py-0.5 hover:bg-gray-50" @click="fillMock(2)">
          代入 mock2@fantasy.test
        </button>
      </div>
    </div>
  </div>
</template>
