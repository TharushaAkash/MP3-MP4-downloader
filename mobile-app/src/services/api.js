import axios from 'axios'
import { Platform } from 'react-native'

const trimSlash = (value = '') => value.replace(/\/$/, '')
const withProtocol = (value = '') => {
  if (!value) return value
  return /^https?:\/\//i.test(value) ? value : `http://${value}`
}

const explicitUrl = trimSlash(withProtocol(process.env.EXPO_PUBLIC_API_URL || ''))
const baseUrl = trimSlash(withProtocol(process.env.EXPO_PUBLIC_API_BASE || ''))
const defaultHost = Platform.OS === 'android' ? '10.0.2.2:5000' : 'localhost:5000'
const host = explicitUrl || baseUrl || `http://${defaultHost}`

export const API_ROOT = explicitUrl || `${host}/api/url`
export const HEALTH_URL = explicitUrl ? explicitUrl.replace(/\/api\/url$/, '/api/health') : `${host}/api/health`

console.log('API Configuration:', { API_ROOT, HEALTH_URL, baseUrl, explicitUrl, host })

export const api = axios.create({
  timeout: 30000,
})

// Add request interceptor for debugging
api.interceptors.request.use(
  (config) => {
    console.log(`[API] Request: ${config.method.toUpperCase()} ${config.url}`)
    return config
  },
  (error) => {
    console.error('[API] Request Error:', error.message)
    return Promise.reject(error)
  }
)

// Add response interceptor for debugging
api.interceptors.response.use(
  (response) => {
    console.log(`[API] Response: ${response.status} ${response.config.url}`)
    return response
  },
  (error) => {
    if (error.response) {
      console.error(`[API] Response Error: ${error.response.status}`, error.response.data)
    } else if (error.request) {
      console.error('[API] Network Error: No response from server', error.message)
    } else {
      console.error('[API] Error:', error.message)
    }
    return Promise.reject(error)
  }
)

export const getFormats = async (url) => {
  try {
    console.log(`[getFormats] Fetching formats for: ${url}`)
    const response = await api.post(API_ROOT, { url })
    console.log('[getFormats] Success:', response.data)
    return response.data
  } catch (error) {
    console.error('[getFormats] Error:', error.message)
    throw error
  }
}

export const getDownloadUrl = ({ url, formatId, ext, title }) => {
  const params = new URLSearchParams({
    url,
    format_id: formatId,
    ext,
    title: title || 'download',
  })
  return `${API_ROOT}/download?${params.toString()}`
}
